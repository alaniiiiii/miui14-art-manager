#!/system/bin/sh
# 美术盒子 - WebUI 调用的执行脚本
# 用法: sh apply.sh <cmd> [args...]
#   status                  输出当前配置(JSON)
#   list <cat>              输出该类别皮肤名列表(每行一个)
#   boot set <skin>         设置开机动画(下次开机生效)
#   boot clear              恢复系统默认开机动画(下次开机生效)
#   zhiwen set <skin>       设置指纹图标并重启 SystemUI
#   zhiwen clear            恢复默认指纹图标
#   charge enable <skin>    启用充电动画 overlay
#   charge disable <skin>   停用充电动画 overlay
#   sound set <skin>        设置充电音效（挂载 ogg/mp3）
#   sound clear             恢复默认音效
#   reboot                  重启设备

MODDIR=${0%/*}
CFG=/data/adb/art_manager
CFGF=$CFG/config
# v1.9.27: 不再创建模块根 product/ 目录。v1.9.26 建了它(且内容为空), 管理器会把这个空目录
# 挂到 /product/overlay, 直接把 ROM 自带 73 个 overlay 全部遮蔽 -> 指纹失效/开机动画重放。
mkdir -p "$CFG" "$MODDIR/product/media/theme/default" "$MODDIR/product/overlay"
# v1.9.36: 删掉了 v1.9.27 加的 `rm -rf "$MODDIR/product"`。
# KSU 安装时会把 zip 里的 system/product 迁移成模块根的 product/（日志里的
# "Handle partition /product"），apply.sh 一执行就把它删了 -> 模块 system/ 永远为空,
# 没有任何文件可挂, 这就是 v1.9.27 之后一直不生效的真正原因。

cfg_get() { grep "^$1=" "$CFGF" 2>/dev/null | cut -d= -f2-; }
cfg_set() {
  [ -f "$CFGF" ] || : > "$CFGF"
  sed -i "/^$1=/d" "$CFGF"
  echo "$1=$2" >> "$CFGF"
}
cfg_del() { sed -i "/^$1=/d" "$CFGF" 2>/dev/null; }
json_esc() { echo "$1" | sed 's/\\/\\\\/g; s/"/\\"/g'; }

# 安全复制: cat 覆盖保 inode，避免 bind mount 失效
safe_install() { # src dst
  mkdir -p "$(dirname "$2")"
  [ -f "$2" ] || : > "$2"
  cat "$1" > "$2"
  chmod 0644 "$2"
}

# v1.9.48 同分区优先硬链接, 省一份空间; 跨分区/失败回退复制
link_or_copy() { # src dst
  mkdir -p "$(dirname "$2")"
  rm -f "$2" 2>/dev/null
  if ln -f "$1" "$2" 2>/dev/null; then
    return 0
  fi
  safe_install "$1" "$2"
}

# 把系统绝对路径换算成 $MODDIR/system/ 下的相对路径
# /system/X -> X；/product/X、/vendor/X -> product/X、vendor/X（经 /system 下的符号链接生效）
rel_of() {
  rel=${1#/}
  case "$rel" in
  system/*) rel=${rel#system/} ;;
  esac
  echo "$rel"
}

# 运行日志（默认关闭，WebUI 可开关；开启时保留最近 300 行），路径: /data/adb/art_manager/log
LOGF=/data/adb/art_manager/log
log() {
  [ "$(cfg_get log)" = "1" ] || return 0
  mkdir -p /data/adb/art_manager
  echo "[$(date '+%Y-%m-%d %H:%M:%S')] $*" >> "$LOGF" 2>/dev/null
  tail -n 300 "$LOGF" > "$LOGF.t" 2>/dev/null && mv "$LOGF.t" "$LOGF" 2>/dev/null
}

# v1.9.21 充电动画根因修复(全程零 binder, 不调用任何系统服务)
# overlay apk 本身完全正常: package=com.android.miui.systemui / targetPackage=com.android.systemui
# isStatic=true / priority=1500。旧版 v1.9.12/13 的 `pm uninstall --user 0` 把它写成了
# "对本用户已卸载", 记录在 /data/system/users/<id>/package-restrictions.xml。
# 本机 cmd/pm 的 binder 调用常态失败(Failed transaction), install-existing 永远修不回来。
# 这里直接删除该 XML 里的隐藏记录: 重启后 PMS 视为已安装, /product/overlay 下的
# 静态 overlay 自动注册并启用 —— 与成熟单模块完全一致, 不需要任何运行时命令。
repair_hidden_pkg() { # $1=pkg; 输出 OK/FAIL, 返回 0/1
  pkg="$1"
  [ -n "$pkg" ] || { echo "ERR: missing pkg"; return 1; }
  hit=0; bad=0
  mkdir -p "$CFG/backup"
  for f in /data/system/users/*/package-restrictions.xml; do
    [ -f "$f" ] || continue
    grep -q "name=\"$pkg\"" "$f" 2>/dev/null || continue
    hit=1
    bn=$(basename "$(dirname "$f")")
    [ -f "$CFG/backup/$bn-package-restrictions.xml.bak" ] || cp -f "$f" "$CFG/backup/$bn-package-restrictions.xml.bak" 2>/dev/null
    t1="$CFG/.pr.t1"; t2="$CFG/.pr.t2"
    before=$(grep -o '<pkg ' "$f" 2>/dev/null | wc -l | tr -d ' ')
    # 先按自闭合标签删除(绝大多数情况), 带子节点时再整段删除
    sed "s/<pkg [^>]*name=\"$pkg\"[^>]*\/>//g" "$f" > "$t1" 2>/dev/null
    if grep -q "name=\"$pkg\"" "$t1" 2>/dev/null; then
      # 先去掉换行(XML 标签间空白无语义), 避免按 ">" 切分时尾记录带出多余字符
      tr -d '\n' < "$t1" > "$t2" 2>/dev/null
      awk -v pkg="$pkg" 'BEGIN{RS=">";ORS=">"}
        { if (skip) { if ($0 ~ /<\/pkg[ \t\r\n]*$/) skip=0; next }
          if (index($0,"<pkg ") && index($0,"name=\"" pkg "\"")) {
            if ($0 ~ /\/[ \t\r\n]*$/) next
            skip=1; next
          }
          print }' "$t2" > "$CFG/.pr.t3" 2>/dev/null && mv -f "$CFG/.pr.t3" "$t1"
    fi
    after=$(grep -o '<pkg ' "$t1" 2>/dev/null | wc -l | tr -d ' ')
    # 校验: 文件非空、目标记录已消失、根标签仍在、pkg 节点数正好少 1, 才覆盖原文件
    if [ -s "$t1" ] && ! grep -q "name=\"$pkg\"" "$t1" 2>/dev/null \
      && grep -q '<package-restrictions' "$t1" && grep -q '</package-restrictions>' "$t1" \
      && [ "$before" -eq $((after + 1)) ]; then
      cat "$t1" > "$f" 2>/dev/null
      if grep -q "name=\"$pkg\"" "$f" 2>/dev/null; then
        bad=1
        echo "FAIL: $f 写入被拒绝(SELinux/权限), 原文件保持不变"
        log "repair_hidden: $f 写入被拒绝"
      else
        echo "OK: 已清除旧版隐藏记录 $pkg ($f)"
        log "repair_hidden: 已清除 $pkg @ $f"
      fi
    else
      bad=1
      echo "FAIL: $f 改写校验失败(原文件保持不变)"
      log "repair_hidden: $f 校验失败"
    fi
    rm -f "$t1" "$t2"
  done
  [ "$hit" = 1 ] || echo "OK: $pkg 无隐藏记录"
  [ "$bad" = 1 ] && return 1
  return 0
}

# v1.9.23 充电动画现场诊断(全读文件, 零 binder, 必须在清 resource-cache 之前调用)
# 1) 隐藏记录 / overlays.xml / apk 是否可见 / 上次开机系统是否生成过 idmap
# 2) packages.xml 里本 overlay 是否被 PMS 登记(codePath 为准), 以及产品 overlay 登记总数
# 3) 系统 SystemUI 真实包名(判断 targetPackage 是否正确) + 是否含 wired_charge_video 资源
charge_diag() { # $1=pkg $2=apk文件名
  pkg="$1"; apkname="$2"
  hidden=否; oms=否; vis=否; idmap=否; reg=未登记; sysname=未知; ovn=0; ovfiles=0
  sysapk=无; suires=无; suia=""; ovlable=?
  for f in /data/system/users/*/package-restrictions.xml; do
    [ -f "$f" ] && grep -q "name=\"$pkg\"" "$f" 2>/dev/null && hidden=是
  done
  [ -f /data/system/overlays.xml ] && grep -q "package=\"$pkg\"" /data/system/overlays.xml 2>/dev/null && oms=是
  if [ -n "$apkname" ]; then
    [ -e "/product/overlay/$apkname" ] && vis=是
    [ -n "$(find /data/resource-cache -name "*$apkname*" 2>/dev/null | head -1)" ] && idmap=是
  fi
  ovfiles=$(ls /product/overlay 2>/dev/null | wc -l | tr -d ' ')
  px=/data/system/packages.xml
  if [ -f "$px" ]; then
    # packages.xml 既可能一行一个包, 也可能属性跨行 -> 先压平成单行再匹配
    flat=$(tr -d '\n' < "$px" 2>/dev/null)
    cp1=$(printf '%s' "$flat" | grep -o "<package [^>]*name=\"$pkg\"[^>]*" | head -1 | sed -n 's/.*codePath="\([^"]*\)".*/\1/p')
    [ -n "$cp1" ] && reg="$cp1"
    ovn=$(printf '%s' "$flat" | grep -o 'codePath="/product/overlay/[^"]*"' | wc -l | tr -d ' ')
    sysname=$(printf '%s' "$flat" | grep -o '<package [^>]*>' | grep 'codePath="[^"]*SystemUI' | head -1 | sed -n 's/.*name="\([^"]*\)".*/\1/p')
    [ -z "$sysname" ] && sysname=未知
    [ "$sysname" = "$pkg" ] && sysname="$sysname(与overlay包重名!)"
  fi
  for p in /system_ext/priv-app/*SystemUI*/*.apk /system/priv-app/*SystemUI*/*.apk; do
    [ -f "$p" ] || continue
    [ -n "$suia" ] || suia=$(basename "$p")
    if grep -qa "wired_charge_video" "$p" 2>/dev/null; then
      suires=有; suia=$(basename "$p"); sysapk="$p"
      ovlable=$(grep -a -o "overlayable" "$p" 2>/dev/null | wc -l | tr -d ' ')
      break
    fi
  done
  lst=无
  grep -q "^$pkg " /data/system/packages.list 2>/dev/null && lst=有
  rom=$(getprop ro.mi.os.version.name 2>/dev/null)
  [ -n "$rom" ] || rom=$(getprop ro.miui.ui.version.name 2>/dev/null)
  [ -n "$rom" ] || rom=未知
  echo "D1: 隐藏=$hidden OMS=$oms 可见=$vis idmap=$idmap product登记=$ovn product文件=$ovfiles"
  echo "D2: $pkg -> $reg list=$lst"
  echo "D3: SystemUI=$sysname @$sysapk"
  echo "D4: $rom/A$(getprop ro.build.version.release 2>/dev/null) wired=$suires($suia) overlayable=$ovlable"
}

# v1.9.34 零 binder 启用静态 overlay: 直接改 /data/system/overlays.xml
# 背景: v1.1.0(可用版本)靠 cmd overlay enable 显式启用; v1.6 为"零 binder"删掉了,
# 而本机 isStatic overlay 并不会自动启用 -> 从此永远不生效。
ensure_overlay_enabled() { # $1=pkg
  pkg="$1"; f=/data/system/overlays.xml
  [ -n "$pkg" ] || { echo "ERR: missing pkg"; return 1; }
  [ -f "$f" ] || { echo "ERR: overlays.xml 不存在"; return 1; }
  mkdir -p "$CFG/backup" 2>/dev/null
  cp -f "$f" "$CFG/backup/overlays.xml.bak" 2>/dev/null
  if ! grep -q "package=\"$pkg\"" "$f" 2>/dev/null; then
    echo "MISS: $pkg 不在 overlays.xml(系统尚未把它识别为 overlay)"
    return 2
  fi
  sed -i "/package=\"$pkg\"/ s/enabled=\"false\"/enabled=\"true\"/" "$f"
  if grep "package=\"$pkg\"" "$f" | grep -q 'enabled="true"'; then
    echo "OK: $pkg 已在 overlays.xml 置为 enabled(重启后生效)"
    return 0
  fi
  echo "FAIL: 未能改写 overlays.xml($pkg)"
  return 1
}

# v1.9.39 WebUI 挂载检测: 一次看清"模块文件到底有没有进系统"
diag_mount() {
  echo "== 挂载检测 =="
  if [ -d /data/adb/magisk ] && [ ! -d /data/adb/ksu ]; then
    echo "[OK] 管理器=Magisk（原生 magic mount）"
  elif [ -d /data/adb/ksu ]; then
    echo "[OK] 管理器=KernelSU 系（overlayfs 兜底）"
  elif [ -d /data/adb/ap ]; then
    echo "[OK] 管理器=APatch（overlayfs 兜底）"
  else
    echo "[!] 未识别管理器"
  fi
  if [ -d /data/adb/modules/meta-overlayfs ]; then
    echo "[!] 检测到 meta-overlayfs 元模块: 会与内置 overlayfs 冲突, 请卸载它"
  else
    echo "[OK] 无 meta-overlayfs 元模块"
  fi
  if awk '$2=="/product/overlay" && $3=="overlay"{f=1} END{exit !f}' /proc/mounts 2>/dev/null; then
    echo "[OK] /product/overlay 已 overlay 挂载"
  else
    echo "[!] /product/overlay 未挂载: 模块文件到不了系统(重启一次或看 mount.log)"
  fi
  n=$(ls /product/overlay 2>/dev/null | wc -l | tr -d ' ')
  if [ "$n" -ge 60 ]; then echo "[OK] /product/overlay 文件数=$n (ROM 原有未被遮蔽)"; else echo "[!] /product/overlay 只有 $n 个文件: 可能被遮蔽了"; fi
  a=/product/overlay/充电动画.apk
  if [ -f "$a" ]; then echo "[OK] 充电动画 apk 在位 ($(wc -c < "$a" | tr -d ' ') 字节)"; else echo "[!] 充电动画 apk 缺失"; fi
  z=/product/media/theme/default/com.android.systemui
  if [ -f "$z" ]; then echo "[OK] 指纹主题文件在位 ($(wc -c < "$z" | tr -d ' ') 字节)"; else echo "[!] 指纹主题文件缺失"; fi
  b=/product/media/bootanimation.zip
  if [ -f "$b" ]; then echo "[OK] 开机动画 $(wc -c < "$b" | tr -d ' ') 字节"; else echo "[!] 开机动画缺失"; fi
  ol=$(cmd overlay list --user 0 2>/dev/null | grep 'com.android.miui.systemui')
  case "$ol" in
    *"[x]"*) echo "[OK] 充电动画 overlay 已启用" ;;
    *"[ ]"*) echo "[!] 充电动画 overlay 已注册但未启用" ;;
    *) echo "[!] 充电动画 overlay 未注册" ;;
  esac
  if ls /data/resource-cache 2>/dev/null | grep -qF "充电动画"; then
    echo "[OK] 系统已生成 idmap"
  else
    echo "[!] 没有 idmap(overlay 未真正应用)"
  fi
  echo "-- mount.log 最近 3 行 --"
  tail -3 /data/adb/art_manager/mount.log 2>/dev/null
}

# v1.9.42 自定义音效: 5 类独立上传, 校验文件头/大小后才落盘
sound_upload() { # type b64file
  t="$1"; b="$2"
  case "$t" in
  charging)   fn=charging.ogg;    ui=1 ;;
  disconnect) fn=disconnect.ogg;  ui=1 ;;
  lock)       fn=Lock.ogg;        ui=1 ;;
  lowbattery) fn=LowBattery.ogg;  ui=1 ;;
  boot)       fn=bootaudio.mp3;   ui=0 ;;
  *) echo "ERR: 未知音效类型($t)"; return 1 ;;
  esac
  UP=/data/adb/art_manager/upload
  [ -f "$UP/$b" ] || { echo "ERR: 未收到上传文件"; return 1; }
  tmp="$UP/_snd.bin"
  base64 -d "$UP/$b" > "$tmp" 2>/dev/null || { rm -f "$tmp"; echo "ERR: base64 解码失败"; return 1; }
  sz=$(wc -c < "$tmp" | tr -d ' ')
  if [ "${sz:-0}" -lt 512 ]; then rm -f "$tmp"; echo "ERR: 文件过小($sz 字节)"; return 1; fi
  if [ "$sz" -gt 524288 ]; then rm -f "$tmp"; echo "ERR: 超过 512KB 上限(当前 $sz 字节)"; return 1; fi
  h=$(dd if="$tmp" bs=1 count=4 2>/dev/null | od -An -tx1 | tr -d ' \n')
  okf=0
  case "$h" in 4f676753*|494433*|fff*) okf=1 ;; esac
  if [ "$okf" = 0 ]; then
    h2=$(dd if="$tmp" bs=1 skip=4 count=4 2>/dev/null | od -An -tx1 | tr -d ' \n')
    case "$h2" in 66747970*) okf=1 ;; esac
  fi
  if [ "$okf" = 0 ]; then rm -f "$tmp"; echo "ERR: 不是有效音频(OGG/MP3/M4A), 文件头=$h"; return 1; fi
  if [ "$ui" = 1 ]; then
    d=""
    for c in /product/media/audio/ui /system/product/media/audio/ui /system/media/audio/ui; do
      [ -d "$c" ] && { d="$c"; break; }
    done
    [ -z "$d" ] && { rm -f "$tmp"; echo "ERR: 找不到系统音效目录"; return 1; }
    rel="$(rel_of "$d")/$fn"
  else
    rel="media/bootaudio.mp3"
  fi
  mkdir -p "$CFG/custom_sound"
  cp -f "$tmp" "$CFG/custom_sound/$fn"
  safe_install "$tmp" "$MODDIR/$rel"
  cur=$(cfg_get sound_targets)
  case " $cur " in *" $rel "*) ;; *) cfg_set sound_targets "$(echo $cur $rel)" ;; esac
  cfg_set sound custom
  rm -f "$tmp" "$UP/$b"
  echo "OK: $fn 已替换, 重启 SystemUI 或设备后生效"
}

# v1.9.44 安装阶段预置 overlay 上层: 大文件复制只在这里(安装时)做一次,
# 开机阶段(overlay_dir)只做 bind + mount, 不再复制。
prep_ovl() {
  for pair in "/product/overlay:$MODDIR/product/overlay" "/product/media/theme/default:$MODDIR/product/media/theme/default"; do
    real="${pair%%:*}"; new="${pair#*:}"
    [ -d "$new" ] || { echo "SKIP 无模块目录 $new"; continue; }
    ovl="/data/adb/art_manager/ovl_$(basename "$real")"
    rm -rf "$ovl" 2>/dev/null
    mkdir -p "$ovl/upper" "$ovl/work" "$ovl/lower" 2>/dev/null
    cp -f "$new"/* "$ovl/upper/" 2>/dev/null
    c=$(ls -dZ "$real" 2>/dev/null | awk '{print $1}'); [ -n "$c" ] || c=u:object_r:system_file:s0
    chcon -R "$c" "$ovl/upper" 2>/dev/null
    echo "OK: $(basename "$real") 上层已预置"
  done
}

# 指纹主题重建: 样式+特效合并（资源并集, effect 叠加在 style 之上）安装到挂载路径
rebuild_zhiwen() { # $1=目标挂载路径 rel
  out="$MODDIR/$1/com.android.systemui"
  style=$(cfg_get zhiwen_style); effect=$(cfg_get zhiwen_effect)
  fA="$MODDIR/assets/zhiwen/$style/com.android.systemui"
  fB="$MODDIR/assets/zhiwen/$effect/com.android.systemui"
  # 皮肤可能已被移除（版本升级裁剪），引用失效时按空处理
  [ -n "$style" ] && [ ! -f "$fA" ] && style=""
  [ -n "$effect" ] && [ ! -f "$fB" ] && effect=""
  if [ -z "$style" ] && [ -z "$effect" ]; then
    rm -f "$out"
    return 0
  fi
  if [ -z "$style" ]; then
    link_or_copy "$fB" "$out"
  elif [ -z "$effect" ]; then
    link_or_copy "$fA" "$out"
  else
    AMZIP="$MODDIR/bin/amzip"
    if [ -f "$AMZIP" ]; then
      chmod 755 "$AMZIP" 2>/dev/null
      restorecon "$AMZIP" 2>/dev/null || chcon u:object_r:adb_data_file:s0 "$AMZIP" 2>/dev/null
    fi
    if [ ! -x "$AMZIP" ]; then
      echo "DIAG: bin=$(ls -lZ "$MODDIR/bin" 2>&1 | tail -n +2 | head -3 | tr '\n' ';')"
      echo "WARN: 合并工具不可用(bin/amzip)，本次仅应用指纹样式"
      safe_install "$fA" "$out"
      return 0
    fi
    TMP=/data/adb/art_manager/tmp
    mkdir -p "$TMP"
    if ! "$AMZIP" merge "$fA" "$fB" "$TMP/out.zip" >/dev/null 2>&1; then
      rm -rf "$TMP"
      echo "WARN: 主题合并失败，本次仅应用指纹样式"
      safe_install "$fA" "$out"
      return 0
    fi
    safe_install "$TMP/out.zip" "$out"
    rm -rf "$TMP"
  fi
  return 0
}

main() {
case "$1" in
status)
  ZS=$(cfg_get zhiwen_style); ZE=$(cfg_get zhiwen_effect); B=$(cfg_get boot); C=$(cfg_get charge); S=$(cfg_get sound)
  ROM=$(getprop ro.mi.os.version.name 2>/dev/null)
  [ -z "$ROM" ] && ROM=$(getprop ro.miui.ui.version.name 2>/dev/null)
  [ -n "$ROM" ] || ROM=unknown
  echo "{"
  echo "  \"rom\": \"$(json_esc "$ROM")\","
  echo "  \"zhiwen\": \"$(json_esc "$ZS")\","
  echo "  \"zhiwen_style\": \"$(json_esc "$ZS")\","
  echo "  \"zhiwen_effect\": \"$(json_esc "$ZE")\","
  echo "  \"boot\": \"$(json_esc "$B")\","
  echo "  \"charge\": \"$(json_esc "$C")\","
  echo "  \"sound\": \"$(json_esc "$S")\","
  echo "  \"log\": \"$(cfg_get log)\""
  echo "}"
  ;;
logctl)
  case "$2" in
  on)
    cfg_set log 1
    echo "OK: 日志已开启（写入 /data/adb/art_manager/log）"
    ;;
  off)
    cfg_set log 0
    rm -f "$LOGF"
    echo "OK: 日志已关闭并清除旧日志"
    ;;
  *)
    echo "log=$(cfg_get log)"
    ;;
  esac
  ;;
list)
  cat_dir="$MODDIR/assets/$2"
  if [ -d "$cat_dir" ]; then
    for d in "$cat_dir"/*/; do
      [ -d "$d" ] || continue
      echo "$(basename "$d")"
    done
  fi
  ;;
boot)
  case "$2" in
  set)
    [ -n "$3" ] || { echo "ERR: missing skin"; return 1; }
    src="$MODDIR/assets/boot/$3/bootanimation.zip"
    [ -f "$src" ] || { echo "ERR: 皮肤不存在: $3"; return 1; }
    # 探测 ROM 实际使用的开机动画路径
    # AOSP bootanimation 加载顺序: /product > /odm > /vendor > /system
    # 必须替换最优先的加载源才生效（odm 无法经 /system 镜像挂载，跳过）
    target=""
    for p in /product/media/bootanimation.zip /vendor/media/bootanimation.zip /system/media/bootanimation.zip; do
      [ -e "$p" ] && { target="$p"; break; }
    done
    [ -z "$target" ] && target=/product/media/bootanimation.zip
    rel=$(rel_of "$target")
    safe_install "$src" "$MODDIR/$rel"
    cfg_set boot_target "$rel"
    cfg_set boot "$3"
    echo "OK: 开机动画已设置为 [$3]（挂载路径: $rel），重启后生效"
    ;;
  clear)
    for rel in vendor/media/bootanimation.zip media/bootanimation.zip product/media/bootanimation.zip odm/media/bootanimation.zip system/media/bootanimation.zip system/product/media/bootanimation.zip; do
      rm -f "$MODDIR/$rel"
    done
    cfg_del boot_target
    cfg_del boot
    echo "OK: 已恢复系统默认开机动画，重启后生效"
    ;;
  esac
  ;;
zhiwen)
  # 样式与特效双选择: style=静态指纹图标, effect=识别光效动画
  case "$2" in
  style|set)
    skin="$3"
    # 兼容 4 参数形式: zhiwen style set <皮肤名>
    case "$skin" in
    set|clear) skin="$4" ;;
    esac
    [ -n "$skin" ] || { echo "ERR: missing skin"; return 1; }
    [ -d "$MODDIR/assets/zhiwen/$skin" ] || { echo "ERR: 皮肤不存在: $skin"; return 1; }
    # 探测主题引擎目录（MIUI14 与澎湃OS 可能不同）
    target_dir=""
    for d in /system/product/media/theme/default /system/media/theme/default; do
      [ -d "$d" ] && { target_dir="$d"; break; }
    done
    [ -z "$target_dir" ] && target_dir=/system/product/media/theme/default
    rel=$(rel_of "$target_dir")
    # 皮肤目录内其他文件(如 com.miui.home)一并挂载
    for f in "$MODDIR/assets/zhiwen/$skin"/*; do
      [ -f "$f" ] || continue
      case "$(basename "$f")" in
      com.android.systemui) continue ;;
      *) safe_install "$f" "$MODDIR/$rel/$(basename "$f")" ;;
      esac
    done
    cfg_set zhiwen_style "$skin"
    cfg_set zhiwen_target "$rel"
    rebuild_zhiwen "$rel"
    killall com.android.systemui 2>/dev/null
    eff=$(cfg_get zhiwen_effect)
    if [ -n "$eff" ]; then
      echo "OK: 指纹样式 [$skin] + 特效 [$eff] 已合并生效，重启 SystemUI/设备后生效"
    else
      echo "OK: 指纹样式 [$skin] 已生效，重启 SystemUI/设备后生效"
    fi
    ;;
  effect)
    skin="$3"
    # 兼容 4 参数形式: zhiwen effect set <皮肤名>
    case "$skin" in
    set|clear) skin="$4" ;;
    esac
    [ -n "$skin" ] || { echo "ERR: missing skin"; return 1; }
    [ -d "$MODDIR/assets/zhiwen/$skin" ] || { echo "ERR: 皮肤不存在: $skin"; return 1; }
    target_dir=""
    for d in /system/product/media/theme/default /system/media/theme/default; do
      [ -d "$d" ] && { target_dir="$d"; break; }
    done
    [ -z "$target_dir" ] && target_dir=/system/product/media/theme/default
    rel=$(rel_of "$target_dir")
    cfg_set zhiwen_effect "$skin"
    cfg_set zhiwen_target "$rel"
    rebuild_zhiwen "$rel"
    killall com.android.systemui 2>/dev/null
    sty=$(cfg_get zhiwen_style)
    if [ -n "$sty" ]; then
      echo "OK: 指纹样式 [$sty] + 特效 [$skin] 已合并生效。注意: 特效需在 系统设置-锁屏-指纹识别效果 开启后才显示"
    else
      echo "OK: 指纹特效 [$skin] 已生效。注意: 特效需在 系统设置-锁屏-指纹识别效果 开启后才显示"
    fi
    ;;
  clear)
    for rel in product/media/theme/default media/theme/default odm/media/theme/default system/media/theme/default system/product/media/theme/default; do
      for f in com.android.systemui com.miui.home; do
        rm -f "$MODDIR/$rel/$f"
      done
    done
    cfg_del zhiwen_target
    cfg_del zhiwen_style
    cfg_del zhiwen_effect
    killall com.android.systemui 2>/dev/null
    echo "OK: 已恢复默认指纹，重启 SystemUI/设备后生效"
    ;;
  esac
  ;;
charge)
  case "$2" in
  enable|set)
    [ -n "$3" ] || { echo "ERR: missing skin"; return 1; }
    src="$MODDIR/assets/charge/$3"
    apk=$(ls "$src"/*.apk 2>/dev/null | head -1)
    [ -n "$apk" ] || { echo "ERR: 皮肤不存在或缺少 apk: $3"; return 1; }
    # v1.9.14 成熟单模块方式(与猫羽雫原版模块完全一致): 只把 apk 放进模块 overlay
    # 目录, 管理器挂载 + PMS 开机扫描自动注册启用。不做任何 pm/cmd overlay 操作
    # (此前的 pm install/cmd overlay/副本清理全部是画蛇添足, 副本清理甚至隐藏了
    # 正常注册的 overlay)
    # v1.9.27 回滚 v1.9.26 的错误: 只能写 system/product/overlay。
    # 写模块根 product/overlay 会让管理器用空目录遮蔽 /product/overlay 整个目录。
    link_or_copy "$apk" "$MODDIR/product/overlay/$(basename "$apk")"
    cfg_set charge "$3"
    pkg=$(head -1 "$src/pkg.txt" 2>/dev/null | tr -d ' \r')
    [ -n "$pkg" ] && cfg_set charge_pkg "$pkg"
    # v1.9.21: 全程零 binder。静态 overlay 由 PMS 开机扫描自动注册启用; 唯一的历史包袱
    # 是旧版误加的"对本用户卸载"隐藏记录, 这里(WebUI 触发, 符合"只在 WebUI 改"的规则)清掉
    if [ -n "$pkg" ]; then
      rep=$(repair_hidden_pkg "$pkg" 2>&1)
      # v1.9.34 恢复 v1.1.0 的关键动作: 显式启用(本机 isStatic overlay 不会自动启用)
      cmd overlay enable --user 0 "$pkg" >/dev/null 2>&1
      eo=$(ensure_overlay_enabled "$pkg" 2>&1)
      case "$rep" in
      *"已清除"*)
        echo "OK: 充电动画 [$3] 已就位；已清除旧版隐藏记录"
        log "charge set: $pkg 隐藏记录已清除"
        ;;
      OK:*)
        echo "OK: 充电动画 [$3] 已就位"
        log "charge set: $pkg 已就位(静态 overlay)"
        ;;
      *)
        echo "FAIL: 充电动画 [$3] 隐藏记录清除失败: $rep"
        log "charge set: $pkg 修复失败: $rep"
        return 1
        ;;
      esac
      case "$eo" in
      OK:*)  echo "OK: $eo" ;;
      MISS:*) echo "PENDING: $eo —— 重启一次让系统识别后再点一次" ;;
      *)     echo "WARN: 启用失败($eo)，已尝试 cmd overlay enable，重启后再试" ;;
      esac
    else
      echo "OK: 充电动画 [$3] 已就位，重启后生效"
    fi
    ;;
  disable|clear)
    cfg_del charge
    cfg_del charge_pkg
    rm -f "$MODDIR"/system/product/overlay/*.apk
    echo "OK: 已停用充电动画，重启后恢复默认"
    ;;
  esac
  ;;
sound)
  case "$2" in
  upload)
    sound_upload "$3" "$4"
    ;;
  set)
    [ -n "$3" ] || { echo "ERR: missing skin"; return 1; }
    src="$MODDIR/assets/sound/$3"
    [ -d "$src" ] || { echo "ERR: 皮肤不存在: $3"; return 1; }
    # 文件名 -> 系统路径映射（探测 product 与 system 两种音频布局）
    targets=""
    for f in "$src"/*; do
      [ -f "$f" ] || continue
      name=$(basename "$f")
      case "$name" in
      charging.ogg|disconnect.ogg|Lock.ogg|LowBattery.ogg)
        t=""
        for d in /system/product/media/audio/ui /system/media/audio/ui; do
          [ -e "$d/$name" ] && { t="$d"; break; }
        done
        [ -z "$t" ] && t=/system/product/media/audio/ui
        rel="$(rel_of "$t")/$name"
        safe_install "$f" "$MODDIR/$rel"
        targets="$targets $rel"
        ;;
      bootaudio.mp3)
        safe_install "$f" "$MODDIR/media/bootaudio.mp3"
        targets="$targets media/bootaudio.mp3"
        ;;
      esac
    done
    [ -n "$targets" ] || { echo "ERR: 皮肤目录没有可用的音效文件"; return 1; }
    cfg_set sound_targets "$targets"
    cfg_set sound "$3"
    killall com.android.systemui 2>/dev/null
    echo "OK: 充电音效已设置为 [$3]，重启 SystemUI 或设备后生效"
    ;;
  clear)
    for rel in $(cfg_get sound_targets); do
      rm -f "$MODDIR/$rel"
    done
    for rel in product/media/audio/ui/charging.ogg product/media/audio/ui/disconnect.ogg product/media/audio/ui/Lock.ogg product/media/audio/ui/LowBattery.ogg media/audio/ui/charging.ogg media/audio/ui/disconnect.ogg media/audio/ui/Lock.ogg media/audio/ui/LowBattery.ogg media/bootaudio.mp3 system/media/bootaudio.mp3; do
      rm -f "$MODDIR/$rel"
    done
    cfg_del sound_targets
    cfg_del sound
    echo "OK: 已恢复默认音效，重启生效"
    ;;
  esac
  ;;
reboot)
  sync
  /system/bin/svc power reboot || /system/bin/reboot
  ;;
custom)
  # 自定义皮肤构建: WebUI 上传的文件经 base64 分块存放在 /data/adb/art_manager/upload/
  #   custom style        上传 1 张图 -> 替换红魔模板的 finger_image_* 12 个槽位 -> 自定义样式
  #   custom effect       上传 N 帧图 -> 替换星光模板 gxzw_star_recognizing_anim_0..25 -> 自定义特效
  #   custom charge       上传 mp4   -> 替换猫羽雫 apk 内 res/raw/mzWiredCharge.mp4 -> 自定义动画
  #   custom boot w h fps 上传 N 帧图 -> 组装 bootanimation.zip(desc.txt+part0) -> 自定义动画
  UP=/data/adb/art_manager/upload
  mkdir -p "$UP"
  AMZIP="$MODDIR/bin/amzip"
  chmod 755 "$AMZIP" 2>/dev/null
  restorecon "$AMZIP" 2>/dev/null || chcon u:object_r:adb_data_file:s0 "$AMZIP" 2>/dev/null
  if [ ! -x "$AMZIP" ]; then
    echo "ERR: 构建工具不可用(amzip)"
    return 1
  fi
  case "$2" in
  info)
    [ -f "$3" ] || { echo "ERR: 文件不存在"; return 1; }
    "$AMZIP" info "$3" || { echo "ERR: 无法读取图片信息(仅支持 PNG/JPG/GIF)"; return 1; }
    ;;
  style)
    if [ -n "$3" ] && [ -f "$3" ]; then
      "$AMZIP" resize "$3" 256 256 "$UP/style.png" 2>/dev/null || { echo "ERR: 图片处理失败(仅支持 PNG/JPG/GIF)"; return 1; }
    else
      [ -f "$UP/style.b64" ] || { echo "ERR: 未上传图片"; return 1; }
      base64 -d "$UP/style.b64" > "$UP/style.png" 2>/dev/null
    fi
    tpl="$MODDIR/assets/zhiwen/红魔指纹/com.android.systemui"
    [ -f "$tpl" ] || { echo "ERR: 缺少模板皮肤(红魔指纹)"; return 1; }
    ops=""
    for d in res/drawable-xxhdpi res/drawable-nxhdpi nightmode/res/drawable-xxhdpi nightmode/res/drawable-nxhdpi; do
      for s in aod grey light normal; do
        ops="$ops --put $d/finger_image_$s.png=$UP/style.png"
      done
    done
    mkdir -p "$MODDIR/assets/zhiwen/自定义"
    if ! "$AMZIP" edit "$tpl" "$MODDIR/assets/zhiwen/自定义/com.android.systemui" $ops >/dev/null 2>&1; then
      echo "ERR: 自定义样式构建失败(图片格式需为 png)"
      return 1
    fi
    cfg_set zhiwen_style "自定义"
    target_dir=""
    for d in /system/product/media/theme/default /system/media/theme/default; do
      [ -d "$d" ] && { target_dir="$d"; break; }
    done
    [ -z "$target_dir" ] && target_dir=/system/product/media/theme/default
    rel=$(rel_of "$target_dir")
    cfg_set zhiwen_target "$rel"
    rebuild_zhiwen "$rel"
    killall com.android.systemui 2>/dev/null
    rm -f "$UP/style.b64" "$UP/style.png"
    echo "OK: 自定义指纹样式已生成并应用，重启 SystemUI/设备后完全生效"
    ;;
  effect)
    if [ $# -ge 3 ]; then
      # 设备端文件模式: custom effect <path1> [path2 ...]
      shift 2
      for p in "$@"; do
        [ -f "$p" ] || { echo "ERR: 文件不存在: $p"; return 1; }
      done
      dims=$("$AMZIP" info "$1" 2>/dev/null) || { echo "ERR: 无法读取图片(仅支持 PNG/JPG/GIF)"; return 1; }
      eval $(awk -v sw=${dims% *} -v shh=${dims#* } 'BEGIN{r=360/sw; if(360/shh<r)r=360/shh; if(r>1)r=1; w=int(sw*r/2)*2; h=int(shh*r/2)*2; if(w<2)w=2; if(h<2)h=2; printf "TW=%d TH=%d",w,h}')
      n=0
      for p in "$@"; do
        kp=$(printf '%04d' $n)
        "$AMZIP" resize "$p" $TW $TH "$UP/f$kp.png" 2>/dev/null || { echo "ERR: 帧处理失败: $p"; return 1; }
        n=$((n+1))
      done
      [ "$n" -gt 26 ] && n=26
    else
      ls "$UP"/effect_*.b64 >/dev/null 2>&1 || { echo "ERR: 未上传帧图"; return 1; }
      n=0
      for f in $(ls "$UP"/effect_*.b64 | sort); do
        base=$(basename "$f" .b64); idx=${base#effect_}
        base64 -d "$f" > "$UP/f$idx.png" 2>/dev/null
        n=$((n+1))
      done
      [ "$n" -gt 0 ] || { echo "ERR: 帧图解码失败"; return 1; }
    fi
    ops=""
    i=0
    for slot in $(seq 0 25); do
      k=$((i % n))
      kp=$(printf '%04d' $k)
      ops="$ops --put res/drawable/gxzw_star_recognizing_anim_${slot}.png=$UP/f$kp.png"
      ops="$ops --put nightmode/res/drawable/gxzw_star_recognizing_anim_${slot}.png=$UP/f$kp.png"
      i=$((i+1))
    done
    tpl="$MODDIR/assets/zhiwen/星光指纹特效/com.android.systemui"
    [ -f "$tpl" ] || { echo "ERR: 缺少模板皮肤(星光指纹特效)"; return 1; }
    mkdir -p "$MODDIR/assets/zhiwen/自定义特效"
    if ! "$AMZIP" edit "$tpl" "$MODDIR/assets/zhiwen/自定义特效/com.android.systemui" $ops >/dev/null 2>&1; then
      echo "ERR: 自定义特效构建失败"
      return 1
    fi
    cfg_set zhiwen_effect "自定义特效"
    target_dir=""
    for d in /system/product/media/theme/default /system/media/theme/default; do
      [ -d "$d" ] && { target_dir="$d"; break; }
    done
    [ -z "$target_dir" ] && target_dir=/system/product/media/theme/default
    rel=$(rel_of "$target_dir")
    cfg_set zhiwen_target "$rel"
    rebuild_zhiwen "$rel"
    killall com.android.systemui 2>/dev/null
    rm -f "$UP"/effect_*.b64 "$UP"/f*.png
    echo "OK: 自定义指纹特效已生成并应用($n 帧循环播放)，重启 SystemUI/设备后生效"
    ;;
  charge)
    if [ -n "$3" ] && [ -f "$3" ]; then
      sz=$(wc -c < "$3")
      [ "$sz" -gt 41943040 ] && { echo "ERR: 视频超过 40MB"; return 1; }
      cp "$3" "$UP/charge.mp4"
    else
      [ -f "$UP/charge.b64" ] || { echo "ERR: 未上传视频"; return 1; }
      base64 -d "$UP/charge.b64" > "$UP/charge.mp4" 2>/dev/null
    fi
    tpl=$(ls "$MODDIR/assets/charge/猫羽雫"/*.apk 2>/dev/null | head -1)
    [ -n "$tpl" ] || { echo "ERR: 缺少模板皮肤(猫羽雫)"; return 1; }
    mkdir -p "$MODDIR/assets/charge/自定义"
    if ! "$AMZIP" edit "$tpl" "$MODDIR/assets/charge/自定义/自定义动画.apk" --put res/raw/mzWiredCharge.mp4="$UP/charge.mp4" >/dev/null 2>&1; then
      echo "ERR: 自定义充电动画构建失败(需标准 mp4)"
      return 1
    fi
    cp "$MODDIR/assets/charge/猫羽雫/pkg.txt" "$MODDIR/assets/charge/自定义/pkg.txt" 2>/dev/null
    rm -f "$UP/charge.b64" "$UP/charge.mp4"
    echo "OK: 自定义充电动画已生成"
    "$0" charge enable "自定义"
    ;;
  boot)
    STG="$UP/bootstg"
    if [ "$3" = "auto" ]; then
      # 设备端文件模式: custom boot auto <path1> [path2 ...]
      shift 3
      [ $# -ge 1 ] || { echo "ERR: 未选择帧图"; return 1; }
      [ $# -le 120 ] || { echo "ERR: 帧数超过 120 张上限"; return 1; }
      for p in "$@"; do
        [ -f "$p" ] || { echo "ERR: 文件不存在: $p"; return 1; }
      done
      dims=$("$AMZIP" info "$1" 2>/dev/null) || { echo "ERR: 无法读取图片(仅支持 PNG/JPG/GIF)"; return 1; }
      eval $(awk -v sw=${dims% *} -v shh=${dims#* } 'BEGIN{r=1080/sw; if(1080/shh<r)r=1080/shh; if(r>1)r=1; w=int(sw*r/2)*2; h=int(shh*r/2)*2; if(w<2)w=2; if(h<2)h=2; printf "w=%d h=%d",w,h}')
      fps=30
      rm -rf "$STG"
      mkdir -p "$STG/part0"
      printf '%s %s %s\np 1 0 part0\n' "$w" "$h" "$fps" > "$STG/desc.txt"
      i=1
      for p in "$@"; do
        "$AMZIP" resize "$p" $w $h "$STG/part0/f$i.png" 2>/dev/null || { echo "ERR: 第 $i 帧处理失败: $p"; rm -rf "$STG"; return 1; }
        i=$((i+1))
      done
      nf=$((i-1))
    else
      w=$3; h=$4; fps=$5
      [ -n "$w" ] && [ -n "$h" ] || { echo "ERR: missing size"; return 1; }
      [ -n "$fps" ] || fps=30
      ls "$UP"/boot_*.b64 >/dev/null 2>&1 || { echo "ERR: 未上传帧图"; return 1; }
      rm -rf "$STG"
      mkdir -p "$STG/part0"
      printf '%s %s %s\np 1 0 part0\n' "$w" "$h" "$fps" > "$STG/desc.txt"
      i=1
      for f in $(ls "$UP"/boot_*.b64 | sort); do
        base64 -d "$f" > "$STG/part0/f$i.png" 2>/dev/null || { echo "ERR: 第 $i 帧解码失败"; rm -rf "$STG"; return 1; }
        i=$((i+1))
      done
      nf=$((i-1))
    fi
    if ! "$AMZIP" pack "$STG" "$MODDIR/assets/boot/自定义/bootanimation.zip" >/dev/null 2>&1; then
      rm -rf "$STG"
      echo "ERR: 自定义开机动画构建失败"
      return 1
    fi
    rm -rf "$STG"
    rm -f "$UP"/boot_*.b64
    target=""
    for p in /product/media/bootanimation.zip /vendor/media/bootanimation.zip /system/media/bootanimation.zip; do
      [ -e "$p" ] && { target="$p"; break; }
    done
    [ -z "$target" ] && target=/product/media/bootanimation.zip
    rel=$(rel_of "$target")
    link_or_copy "$MODDIR/assets/boot/自定义/bootanimation.zip" "$MODDIR/$rel"
    cfg_set boot_target "$rel"
    cfg_set boot "自定义"
    echo "OK: 自定义开机动画已生成并应用($nf 帧 ${w}x${h}@${fps})，重启后生效"
    ;;
  *)
    echo "ERR: unknown custom cmd: $2"
    return 1
    ;;
  esac
  ;;
repair_hidden)
  # v1.9.21: 清除旧版 pm uninstall 留下的隐藏记录(零 binder), 供安装阶段/开机兜底调用
  repair_hidden_pkg "$2"
  ;;
diag_charge)
  # v1.9.22: 充电动画现场诊断(零 binder), 安装界面/WebUI 均可调用
  charge_diag "$2" "$3"
  ;;
ensure_overlay)
  # v1.9.34: 零 binder 兜底 = 直接改 /data/system/overlays.xml 把该包设为 enabled。
  # 等价于 cmd overlay enable。binder 常态失效时这是唯一能让静态 overlay 真正启用的路。
  ensure_overlay_enabled "$2"
  ;;
diag_mount)
  diag_mount
  ;;
prep_ovl)
  prep_ovl
  ;;
preload)
  # 安装阶段预置: 把已配置皮肤的文件写入 $MODDIR/system（此时是 modules_update 目录）
  # 首次开机 KSU 挂载阶段即可见 → 一次重启全部生效。不做 killall/cmd overlay 等运行时操作。
  st=$(cfg_get zhiwen_style); ef=$(cfg_get zhiwen_effect)
  if [ -n "$st" ] || [ -n "$ef" ]; then
    target_dir=""
    for d in /system/product/media/theme/default /system/media/theme/default; do
      [ -d "$d" ] && { target_dir="$d"; break; }
    done
    [ -z "$target_dir" ] && target_dir=/system/product/media/theme/default
    rel=$(rel_of "$target_dir")
    cfg_set zhiwen_target "$rel"
    rebuild_zhiwen "$rel"
  fi
  bt=$(cfg_get boot)
  if [ -n "$bt" ] && [ -f "$MODDIR/assets/boot/$bt/bootanimation.zip" ]; then
    target=""
    for p in /product/media/bootanimation.zip /vendor/media/bootanimation.zip /system/media/bootanimation.zip; do
      [ -e "$p" ] && { target="$p"; break; }
    done
    [ -z "$target" ] && target=/product/media/bootanimation.zip
    rel=$(rel_of "$target")
    link_or_copy "$MODDIR/assets/boot/$bt/bootanimation.zip" "$MODDIR/$rel"
    cfg_set boot_target "$rel"
  fi
  ch=$(cfg_get charge)
  if [ -n "$ch" ]; then
    apk=$(ls "$MODDIR/assets/charge/$ch"/*.apk 2>/dev/null | head -1)
    # v1.9.27: 只写 system/product/overlay（管理器会映射到 /product/overlay）
    [ -n "$apk" ] && link_or_copy "$apk" "$MODDIR/product/overlay/$(basename "$apk")"
  fi
  so=$(cfg_get sound)
  if [ -n "$so" ] && [ -d "$MODDIR/assets/sound/$so" ]; then
    targets=""
    for f in "$MODDIR/assets/sound/$so"/*; do
      [ -f "$f" ] || continue
      name=$(basename "$f")
      case "$name" in
      charging.ogg|disconnect.ogg|Lock.ogg|LowBattery.ogg)
        t=""
        for d in /system/product/media/audio/ui /system/media/audio/ui; do
          [ -e "$d/$name" ] && { t="$d"; break; }
        done
        [ -z "$t" ] && t=/system/product/media/audio/ui
        rel="$(rel_of "$t")/$name"
        safe_install "$f" "$MODDIR/$rel"
        targets="$targets $rel"
        ;;
      bootaudio.mp3)
        safe_install "$f" "$MODDIR/media/bootaudio.mp3"
        targets="$targets media/bootaudio.mp3"
        ;;
      esac
    done
    [ -n "$targets" ] && cfg_set sound_targets "$targets"
  fi
  echo "OK: preload 完成"
  ;;
*)
  echo "ERR: unknown cmd: $1"
  return 1
  ;;
esac
}

# 入口: 执行并把输出与返回码写入日志（WebUI 只显示 stdout，日志包含 stderr）
OUT=$(main "$@" 2>&1); RC=$?
[ -n "$OUT" ] && echo "$OUT"
log "cmd=[$*] rc=$RC out=[$(printf '%s' "$OUT" | tr '\n' '|' | cut -c1-400)]"
exit $RC

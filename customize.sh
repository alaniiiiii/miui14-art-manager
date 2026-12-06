#!/bin/bash
SKIPUNZIP=0
PROPFILE=false
POSTFSDATA=true
LATESTARTSERVICE=false

ui_print "=============================="
ui_print "  miui14美化模块 v1.9.48"
ui_print "  指纹/充电/开机动画/充电音效"
ui_print "=============================="

# v1.9.23 充电动画现场诊断: 必须在下面清 resource-cache 之前跑,
# 读的是"上一次开机"系统留下的真实状态(idmap 是否生成过), 全部只读文件、零 binder
CFG=/data/adb/art_manager
CFGF="$CFG/config"
cskin=$(sed -n 's/^charge=//p' "$CFGF" 2>/dev/null | head -1)
if [ -n "$cskin" ]; then
  cpkg=$(head -1 "$MODPATH/assets/charge/$cskin/pkg.txt" 2>/dev/null | tr -d ' \r')
  capk=$(ls "$MODPATH/assets/charge/$cskin"/*.apk 2>/dev/null | head -1)
  if [ -n "$cpkg" ]; then
    dg=$(sh "$MODPATH/apply.sh" diag_charge "$cpkg" "$(basename "$capk")" 2>&1)
    d1=$(printf '%s\n' "$dg" | sed -n 1p)
    d2=$(printf '%s\n' "$dg" | sed -n 2p)
    d3=$(printf '%s\n' "$dg" | sed -n 3p)
    d4=$(printf '%s\n' "$dg" | sed -n 4p)
    [ -n "$d1" ] && ui_print "- $d1"
    [ -n "$d2" ] && ui_print "- $d2"
    [ -n "$d3" ] && ui_print "- $d3"
    [ -n "$d4" ] && ui_print "- $d4"
    {
      echo "== art_manager 充电动画诊断 =="
      printf '%s\n' "$d1" "$d2" "$d3" "$d4"
      echo "== /product/overlay =="
      ls -l /product/overlay 2>/dev/null
      echo "== 一致性 =="
      if [ -f "/product/overlay/$(basename "$capk")" ]; then
        cmp -s "$capk" "/product/overlay/$(basename "$capk")" && echo "overlay 里是新 apk: 是" || echo "overlay 里是新 apk: 否(是旧文件)"
      else
        echo "overlay 里没有该 apk"
      fi
      echo "== 模块根 product(应为空/不存在) =="
      ls -l "$MODPATH/product" 2>/dev/null || echo "无"
      echo "== 主题目录探测(指纹) =="
      for d in /product/media/theme/default /system/media/theme/default /system/product/media/theme/default /data/system/theme; do
        echo "-- $d --"
        ls -l "$d" 2>/dev/null | head -12
      done
      echo "== 模块内 apk =="
      ls -l "$MODPATH/assets/charge/$cskin" 2>/dev/null
      echo "== overlay 相关属性 =="
      getprop 2>/dev/null | grep -i overlay
      echo "== packages.list systemui =="
      grep -i systemui /data/system/packages.list 2>/dev/null
      echo "== packages.xml: com.android.miui.systemui 完整条目 =="
      tr -d '\n' < /data/system/packages.xml 2>/dev/null | grep -o '<package [^>]*com\.android\.miui\.systemui[^>]*>' | head -2
      echo "== overlays.xml =="
      head -c 4000 /data/system/overlays.xml 2>/dev/null
      echo "== package-restrictions 中的记录 =="
      grep -o '<pkg [^>]*com\.android\.miui\.systemui[^>]*>' /data/system/users/*/package-restrictions.xml 2>/dev/null
    } > /sdcard/art_diag.txt 2>&1
    ui_print "- 诊断已写入 /sdcard/art_diag.txt"
  fi
fi

# v1.9.24: 充电动画 overlay 改用独立包名(旧名与系统里真实存在的同名包冲突, 会被 PMS 直接丢弃),
# 同步配置里的 charge_pkg, 避免旧包名残留在后续检测逻辑里
if [ -n "$cpkg" ]; then
  mkdir -p "$CFG" 2>/dev/null
  if [ -f "$CFGF" ]; then
    sed -i "/^charge_pkg=/d" "$CFGF" 2>/dev/null
  fi
  echo "charge_pkg=$cpkg" >> "$CFGF"
  # v1.9.34: 安装阶段就把 overlays.xml 里该包置为 enabled(零 binder)
  eo=$(sh "$MODPATH/apply.sh" ensure_overlay "$cpkg" 2>&1)
  ui_print "- overlay 启用: $eo"
fi

# 移除旧的三个独立模块，避免重复挂载冲突
for old in miui14zhiwen ChargeChange Beautify; do
  if [ -d "/data/adb/modules/$old" ]; then
    touch "/data/adb/modules/$old/remove"
    ui_print "- 已标记移除旧模块: $old"
  fi
  if [ -d "/data/adb/modules_update/$old" ]; then
    touch "/data/adb/modules_update/$old/remove"
  fi
done

# 清理历史版本遗留的重复模块目录（module.prop 曾带 BOM 导致 id 解析异常，
# 安装目录命名错乱堆积出多个同名模块；凡 id=art_manager 但不是本次安装目标的都标记移除）
# v1.9.35: 排除标准的 /data/adb/modules/art_manager —— 之前把它也标记 remove,
# KSU 会用"删除旧模块"的流程覆盖安装, 结果把刚解压的 system/ 内容一起弄丢。
for d in /data/adb/modules/* /data/adb/modules_update/*; do
  [ -d "$d" ] || continue
  [ "$d" = "$MODPATH" ] && continue
  [ "$(basename "$d")" = "art_manager" ] && continue
  if grep -q 'id=art_manager' "$d/module.prop" 2>/dev/null; then
    touch "$d/remove"
    ui_print "- 已标记清理重复模块目录: $(basename "$d")"
  fi
done

# v1.9.32: 只删本模块相关的 idmap/缓存, 不再全量清空。
# 全量清 /data/resource-cache 会让下次开机重建全部 50+ 个 overlay 的 idmap, 开机明显变慢;
# 参考的成熟单模块 uninstall.sh 也只按文件名清理自己那一个。
find /data/resource-cache -name "*充电动画*" -type f -delete 2>/dev/null
find /data/system/package_cache -name "*充电动画*" -delete 2>/dev/null
# v1.9.46 覆盖安装清理: 旧版 overlay 预置目录(可能残缺)、未完成的上传、已废弃的顶层 product/
CFG_DIR=/data/adb/art_manager
rm -rf "$CFG_DIR"/ovl_* 2>/dev/null
rm -rf "$CFG_DIR"/upload/* 2>/dev/null
OLDMOD=/data/adb/modules/art_manager
if [ -d "$OLDMOD" ]; then
  rm -rf "$OLDMOD/product" "$OLDMOD/system/product" 2>/dev/null
  rm -f "$OLDMOD/disable" "$OLDMOD/remove" 2>/dev/null
  ui_print "- 已清理旧模块残留(product/system.product/disable/remove)"
fi
# 保留: config(皮肤选择)、custom_*(自定义资源)、custom_sound(自定义音效)

rm -rf /data/magisk_backup_* 2>/dev/null
rm -rf /cache/* 2>/dev/null

# 持久化配置目录（模块更新不丢皮肤选择）
CFG=/data/adb/art_manager
mkdir -p "$CFG"

# v1.6.0 配置迁移: 旧的 zhiwen=<皮肤> 视为指纹样式
CFGF="$CFG/config"
if [ -f "$CFGF" ] && grep -q '^zhiwen=' "$CFGF" && ! grep -q '^zhiwen_style=' "$CFGF"; then
  old=$(sed -n 's/^zhiwen=//p' "$CFGF" | head -1)
  [ -n "$old" ] && echo "zhiwen_style=$old" >> "$CFGF"
fi

# v1.6.1 配置迁移: 星光指纹 改名 星光指纹特效
if [ -f "$CFGF" ]; then
  sed -i 's/^zhiwen_style=星光指纹$/zhiwen_style=星光指纹特效/; s/^zhiwen=星光指纹$/zhiwen=星光指纹特效/' "$CFGF"
fi

set_perm_recursive $MODPATH 0 0 0755 0644
chmod 755 $MODPATH/apply.sh $MODPATH/post-fs-data.sh 2>/dev/null
chcon u:object_r:system_file:s0 "$MODPATH/apply.sh" "$MODPATH/post-fs-data.sh" 2>/dev/null
ui_print "- 内置 overlayfs 挂载：开机把 product/ 合并进 /product（无需元模块）"
ui_print "- 挂载结果可在 /data/adb/art_manager/mount.log 查看"
# amzip 双保险: 优先用 zip 内的 ELF，若管理器解压跳过了可执行文件，从 base64 文本还原
if [ ! -f "$MODPATH/bin/amzip" ]; then
  mkdir -p "$MODPATH/bin"
  if [ -f "$MODPATH/assets/amzip.b64" ] && base64 -d "$MODPATH/assets/amzip.b64" > "$MODPATH/bin/amzip" 2>/dev/null; then
    ui_print "- amzip 已从内置文本还原"
  else
    ui_print "!! amzip 还原失败，指纹样式+特效合并将不可用"
  fi
fi
if [ -f "$MODPATH/bin/amzip" ]; then
  chmod 755 "$MODPATH/bin/amzip" 2>/dev/null
  chcon u:object_r:adb_data_file:s0 "$MODPATH/bin/amzip" 2>/dev/null
  ui_print "- 合并工具 bin/amzip 就绪"
else
  ui_print "!! 警告: bin/amzip 未提取到，指纹样式+特效合并将不可用"
fi

# v1.9.21 充电动画根因修复(全程零 binder, 不调用任何系统服务):
# overlay apk 本身完全正常(package=com.android.miui.systemui, targetPackage=com.android.systemui,
# isStatic=true, priority=1500)。真正的病根是旧版 v1.9.12/13 用 `pm uninstall --user 0`
# 把这个系统包写成了"对本用户已卸载", 隐藏记录存在 /data/system/users/*/package-restrictions.xml;
# 本机 cmd/pm 的 binder 调用常态失败(Failed transaction), 用 install-existing 永远修不回来。
# 所以安装阶段直接以 root 改 XML 删掉隐藏记录(先备份), 重启后 PMS 视为已安装,
# /product/overlay 下的静态 overlay 自动注册并启用 —— 与成熟单模块完全一致。
pkgs=""
for pf in "$MODPATH"/assets/charge/*/pkg.txt; do
  [ -f "$pf" ] || continue
  p=$(head -1 "$pf" | tr -d ' \r')
  [ -n "$p" ] || continue
  case " $pkgs " in *" $p "*) continue ;; esac
  pkgs="$pkgs $p"
done
if [ -f "$CFGF" ]; then
  p=$(sed -n 's/^charge_pkg=//p' "$CFGF" | head -1)
  [ -n "$p" ] && case " $pkgs " in *" $p "*) ;; *) pkgs="$pkgs $p" ;; esac
fi
for p in $pkgs; do
  rep=$(sh "$MODPATH/apply.sh" repair_hidden "$p" 2>&1)
  case "$rep" in
  *"已清除"*) ui_print "- 充电动画: 已清除旧版隐藏记录, 重启后自动生效 ($p)" ;;
  OK:*)       ui_print "- 充电动画: 没有旧版隐藏记录（说明问题不在这里）" ;;
  *)          ui_print "!! 充电动画隐藏记录清理失败: $rep"
              ui_print "!! 原文件已备份到 /data/adb/art_manager/backup/, 请截图发给作者" ;;
  esac
done

# 首次安装（无历史配置）写入默认皮肤配置，下面的 preload 立即生成挂载文件
if [ ! -s "$CFG/config" ]; then
  {
    echo "zhiwen_style=红魔指纹"
    echo "charge=猫羽雫"
    echo "boot=甘城猫猫"
  } > "$CFG/config"
  ui_print "- 已预设默认皮肤（安装时即生成挂载文件）:"
  ui_print "  指纹样式: 红魔指纹"
  ui_print "  充电动画: 猫羽雫"
  ui_print "  开机动画: 甘城猫猫"
else
  ui_print "- 检测到已有皮肤配置，本次安装内已重新生成挂载文件"
fi

# 清理引用了已删除皮肤的历史配置（版本升级裁剪皮肤后避免残留无效选择）
if [ -f "$CFGF" ]; then
  for k in zhiwen_style zhiwen_effect boot charge sound; do
    v=$(sed -n "s/^$k=//p" "$CFGF" | head -1)
    [ -z "$v" ] && continue
    case "$k" in
    zhiwen_style|zhiwen_effect) d="$MODPATH/assets/zhiwen/$v" ;;
    boot) d="$MODPATH/assets/boot/$v" ;;
    charge) d="$MODPATH/assets/charge/$v" ;;
    sound) d="$MODPATH/assets/sound/$v" ;;
    esac
    [ -n "$d" ] && [ ! -d "$d" ] && sed -i "/^$k=/d" "$CFGF"
  done
fi

# v1.9.24: 充电动画 overlay 已换新包名(旧名与系统里真实存在的同名包冲突)并重新签名。
# 旧的自定义动画是"旧包名 + amzip 未重签"的产物, PMS 必然拒绝, 会表现为"点了也没用"。
# 这里把选择切回内置皮肤, 并在安装界面明确提示, 避免刷完还是"不生效"再排查一轮。
csel=$(sed -n 's/^charge=//p' "$CFGF" 2>/dev/null | head -1)
if [ "$csel" = "自定义" ]; then
  oldpkg=$(head -1 "/data/adb/modules/art_manager/assets/charge/自定义/pkg.txt" 2>/dev/null | tr -d ' \r')
  tmplpkg=$(head -1 "$MODPATH/assets/charge/猫羽雫/pkg.txt" 2>/dev/null | tr -d ' \r')
  if [ -n "$oldpkg" ] && [ "$oldpkg" != "$tmplpkg" ]; then
    sed -i "/^charge=/d" "$CFGF"
    echo "charge=猫羽雫" >> "$CFGF"
    ui_print "- 自定义充电动画为旧签名产物, 已切回内置「猫羽雫」"
    ui_print "  请刷完后在 WebUI 重新上传自定义动画(旧文件需重做)"
  fi
fi
# 兜底: 无论历史配置怎样, 安装完成后充电动画必须有一个可用的默认选择
if [ -f "$CFGF" ] && ! grep -q '^charge=' "$CFGF" 2>/dev/null; then
  echo "charge=猫羽雫" >> "$CFGF"
  ui_print "- 已补回默认充电动画: 猫羽雫"
fi

# 预置已配置皮肤的文件到本次安装目录（modules_update），首次开机挂载阶段即可见，一次重启全部生效
# v1.9.17: preload 报错原样输出到安装界面, 并对写入产物做存在性校验 — 所有写入
# 相关的问题都在安装阶段当场暴露, 不静默、不留到开机才发现
PRE_OUT=$(sh "$MODPATH/apply.sh" preload 2>&1)
sh "$MODPATH/apply.sh" prep_ovl >/dev/null 2>&1
echo "$PRE_OUT" | grep -qE 'ERR|WARN' && ui_print "!! 预置过程报错: $PRE_OUT"
miss=0
if grep -q '^charge=' "$CFGF" 2>/dev/null; then
  if [ -z "$(ls "$MODPATH"/product/overlay/*.apk 2>/dev/null)" ]; then
    ui_print "!! 预置校验失败: 充电动画 apk 未写入模块目录, 充电动画将不生效"; miss=1
  fi
fi
if grep -q '^boot=' "$CFGF" 2>/dev/null; then
  # 直接搜模块树, 不依赖 boot_target 配置值(旧版本配置残留会导致误报)
  if [ -z "$(find "$MODPATH/product" -name bootanimation.zip 2>/dev/null)" ]; then
    ui_print "!! 预置校验失败: 开机动画未写入模块目录, 开机动画将不生效"; miss=1
  fi
fi
if grep -q '^zhiwen_target=' "$CFGF" 2>/dev/null; then
  zt=$(sed -n 's/^zhiwen_target=//p' "$CFGF" | head -1)
  if [ -z "$(ls "$MODPATH/$zt/" 2>/dev/null)" ]; then
    ui_print "!! 预置校验失败: 指纹主题未写入模块目录, 指纹样式将不生效"; miss=1
  fi
fi
[ "$miss" = 0 ] && ui_print "- 预置产物校验通过（指纹/充电/开机动画文件均在位）"

# 防御性清理: 已下架皮肤在旧版本安装目录里的残留(特效一二三/海天/OPPO息屏等)
for d in "指纹特效一" "指纹特效二" "指纹特效三" "OPPO息屏特效" "海天充电动画" "灵魂潮汐鲨鲨酱" "灵魂潮汐鲨鲨酱-澎湃版"; do
  rm -rf "$MODPATH/assets/zhiwen/$d" "$MODPATH/assets/charge/$d" 2>/dev/null
done

# 保留旧目录里用户构建的自定义皮肤(模块目录更新时会整体替换)
OLDM=/data/adb/modules/art_manager
for d in 自定义样式 自定义特效; do
  if [ -d "$OLDM/assets/zhiwen/$d" ] && [ ! -d "$MODPATH/assets/zhiwen/$d" ]; then
    cp -r "$OLDM/assets/zhiwen/$d" "$MODPATH/assets/zhiwen/$d" 2>/dev/null
  fi
done

ui_print "- 安装完成"
ui_print "- 请在管理器中打开本模块的 WebUI 管理皮肤"

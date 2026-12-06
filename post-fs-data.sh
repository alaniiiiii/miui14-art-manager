#!/system/bin/sh
# v1.9.38: KSU 原生挂载只处理模块的 system/, 而 /system/product 是指向独立分区
# /product 的符号链接, KSU 跟不过去 -> product/ 下的内容永远到不了 /product。
# meta-overlayfs 元模块就是干这个的; 用户删掉后需要我们自己挂。
# 做法: 目标已存在 -> 文件级 bind; 目标不存在 -> overlayfs 合并(零拷贝、原内容全保留)。
# 绝不使用 tmpfs 整目录覆盖(v1.9.24 那样会把 ROM 自带 73 个 overlay 清空, 直接开不了机)。
MODDIR=${0%/*}
CFG=/data/adb/art_manager
CFGF=$CFG/config
LOGF=$CFG/mount.log

[ -f "$CFGF" ] || exit 0
mkdir -p "$CFG"

# v1.9.41 管理器分流:
# - Magisk: product/ 顶层目录由 magic mount 原生处理, 不需要也不应该再挂一层
# - 元模块 meta-overlayfs: 接管整条挂载链, 我们再挂会冲突 -> 直接跳过
if [ -d /data/adb/magisk ] && [ ! -d /data/adb/ksu ]; then
  echo "---- boot $(date '+%m-%d %H:%M') Magisk: 依赖 magic mount, 跳过 ----" >> "$LOGF"
  exit 0
fi
if [ -d /data/adb/modules/meta-overlayfs ]; then
  echo "---- boot $(date '+%m-%d %H:%M') 跳过: 检测到 meta-overlayfs 元模块 ----" >> "$LOGF"
  exit 0
fi
echo "---- boot $(date '+%m-%d %H:%M') KSU/APatch: overlayfs 模式 ----" >> "$LOGF"

cfg_get() { grep "^$1=" "$CFGF" 2>/dev/null | cut -d= -f2-; }
is_mounted() { grep -qs " $1 " /proc/mounts; }
ctx_of() { ls -dZ "$1" 2>/dev/null | awk '{print $1}'; }
ok() { echo "$*" >> "$LOGF"; }

bind_file() { # src dst
  [ -f "$1" ] || { ok "SKIP src missing: $1"; return 1; }
  [ -e "$2" ] || { ok "SKIP dst missing: $2"; return 1; }
  is_mounted "$2" && { ok "OK(already) $2"; return 0; }
  c=$(ctx_of "$2"); [ -n "$c" ] || c=u:object_r:system_file:s0
  chcon "$c" "$1" 2>/dev/null
  mount -o bind "$1" "$2" 2>>"$LOGF" && { ok "OK(bind) $2"; return 0; }
  ok "FAIL(bind) $2"; return 1
}

# v1.9.45 upper 完全由安装阶段(customize.sh -> apply.sh prep_ovl)预置。
# 开机只做: 清空 work 空目录(毫秒级) + bind lower + overlay mount。
# 不复制、不改上下文、不补写任何文件; upper 缺失直接报 FAIL 让用户重装模块。
overlay_dir() { # real new
  real="$1"; new="$2"
  [ -d "$real" ] || { ok "SKIP no dir $real"; return 1; }
  [ -d "$new" ] || { ok "SKIP no module dir $new"; return 1; }
  is_mounted "$real" && { ok "OK(already) $real"; return 0; }
  ovl="$CFG/ovl_$(basename "$real")"
  if [ ! -d "$ovl/upper" ] || [ -z "$(ls "$ovl/upper" 2>/dev/null | head -1)" ]; then
    ok "FAIL upper 未预置(应在安装阶段完成), 请重装模块: $real"
    return 1
  fi
  rm -rf "$ovl/work" 2>/dev/null
  mkdir -p "$ovl/work" "$ovl/lower" 2>/dev/null
  mount --bind "$real" "$ovl/lower" 2>>"$LOGF" || { ok "FAIL(bind lower) $real"; return 1; }
  if [ -z "$(ls "$ovl/lower" 2>/dev/null | head -1)" ]; then
    ok "FAIL(lower empty) $real"; return 1
  fi
  if mount -t overlay overlay -o "lowerdir=$ovl/lower,upperdir=$ovl/upper,workdir=$ovl/work" "$real" 2>>"$LOGF"; then
    ok "OK(overlayfs) $real"
    return 0
  fi
  ok "FAIL(overlayfs) $real"; return 1
}

# ===== 充电动画 overlay apk =====
need_ovl=0
for apk in "$MODDIR"/product/overlay/*.apk; do
  [ -f "$apk" ] || continue
  dst="/product/overlay/$(basename "$apk")"
  if [ -e "$dst" ]; then bind_file "$apk" "$dst"; else need_ovl=1; fi
done
[ "$need_ovl" = 1 ] && overlay_dir /product/overlay "$MODDIR/product/overlay"

# ===== 指纹主题 =====
zdir="$MODDIR/product/media/theme/default"
if [ -d "$zdir" ]; then
  need=0
  for f in "$zdir"/*; do
    [ -f "$f" ] || continue
    dst="/product/media/theme/default/$(basename "$f")"
    if [ -e "$dst" ]; then bind_file "$f" "$dst"; else need=1; fi
  done
  [ "$need" = 1 ] && overlay_dir /product/media/theme/default "$zdir"
fi

# ===== 开机动画 =====
if [ -f "$MODDIR/product/media/bootanimation.zip" ]; then
  bind_file "$MODDIR/product/media/bootanimation.zip" /product/media/bootanimation.zip
fi

# ===== 充电音效 =====
# rel 已经是 $MODDIR 下的相对路径(含 product/ 前缀), 直接取即可
for rel in $(cfg_get sound_targets); do
  [ -n "$rel" ] || continue
  src="$MODDIR/$rel"; dst="/$rel"
  if [ -e "$dst" ]; then bind_file "$src" "$dst"; else ok "SKIP sound dst missing: $dst"; fi
done

exit 0

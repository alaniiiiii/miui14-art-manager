#!/system/bin/sh
rm -rf /data/adb/art_manager
find /data/resource-cache /data/system/package_cache -type f 2>/dev/null -exec rm -f {} \;

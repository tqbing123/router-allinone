#!/bin/sh
# ================================================
# KUCAT 三件套一键安装
#   主题 luci-theme-kucat 3.3.2-r20260329
#   设置 luci-app-kucat-config 2.2.1-r20260312
#   汉化 luci-i18n-kucat-config-zh-cn（版本号 0）
# 适用 apk-tools 3.x 与 opkg 固件，自动识别架构
# 用法 sh kucat.sh    预检 DRY=1 sh kucat.sh
# ================================================
set -u
TV=luci-theme-kucat-3.3.2-r20260329
CFG=luci-app-kucat-config_2.2.1-r20260312_all.ipk
I18N=luci-i18n-kucat-config-zh-cn_0_all.ipk
GT=https://github.com/sirpdboy/luci-theme-kucat/releases/download/v3.3.2
GC=https://github.com/sirpdboy/luci-app-kucat-config/releases/download/v2.2.1
T=/tmp/kucat.$$
LIST=/root/kucat-files.txt
DRY=${DRY:-0}
rm -rf $T; mkdir -p $T; : > $LIST

[ -f /etc/openwrt_release ] || { echo "非 OpenWrt"; exit 1; }
A=$(grep '^DISTRIB_ARCH=' /etc/openwrt_release | cut -d= -f2 | tr -d "'\"")
[ -n "$A" ] || A=$(uname -m)
if command -v apk >/dev/null 2>&1; then PM=apk; else PM=opkg; fi
echo "架构 $A  包管理 $PM  DRY=$DRY"

get(){
  for p in https://ghfast.top/ https://gh-proxy.com/ ""; do
    curl -fsSL -m 40 -o "$2" "$p$1" 2>/dev/null && return 0
  done
  echo "下载失败 $1"; return 1
}

if [ $PM = apk ]; then TB=SNAPSHOT-$A.tar.gz
else TB=openwrt-24.10-$A.tar.gz; fi
get $GT/$TB $T/theme.tgz || exit 1
mkdir -p $T/th
tar -xzf $T/theme.tgz -C $T/th || { echo "解包失败"; exit 1; }
TP=$(find $T/th -name 'luci-theme-kucat*.apk' -type f | head -1)
[ -n "$TP" ] || TP=$(find $T/th -name 'luci-theme-kucat*.ipk' -type f | head -1)
[ -n "$TP" ] || { echo "包内无主题文件"; exit 1; }
echo "主题包 $(wc -c < $TP) 字节 $(basename $TP)"

for f in $CFG $I18N; do
  get $GC/$f $T/$f || exit 1
  echo "$f $(wc -c < $T/$f) 字节"
done
if [ $DRY = 1 ]; then echo "预检通过，未安装"; rm -rf $T; exit 0; fi

case $TP in
*.apk)
  if apk info -v 2>/dev/null | grep -q $TV
  then echo "主题已是目标版本，跳过"
  else apk add --allow-untrusted $TP || exit 1; fi ;;
*.ipk)
  if opkg list-installed 2>/dev/null | grep -q luci-theme-kucat
  then echo "主题已安装，跳过"
  else opkg install $TP || exit 1; fi ;;
esac

for f in $CFG $I18N; do
  mkdir -p $T/x
  tar -xzf $T/$f -C $T/x || exit 1
  tar -tzf $T/x/data.tar.gz | grep -v '/$' >> $LIST
  tar -xzf $T/x/data.tar.gz -C / || exit 1
  rm -rf $T/x
  echo "$f 已落位"
done

for s in /etc/uci-defaults/luci-kucat-config \
         /etc/uci-defaults/luci-i18n-kucat-config-zh-cn; do
  [ -f $s ] && sh $s
  rm -f $s
done
/etc/init.d/rpcd restart
rm -f /tmp/luci-indexcache*
rm -rf /tmp/luci-modulecache
sort -u $LIST > $LIST.s && mv $LIST.s $LIST
echo "文件清单 $LIST 共 $(wc -l < $LIST) 行"

cat > /root/kucat-uninstall.sh <<'EOS'
#!/bin/sh
L=/root/kucat-files.txt
[ -f $L ] || { echo "缺清单 $L"; exit 1; }
while read -r f; do
  case $f in
    /*)  [ -f "$f" ] && rm -f "$f" ;;
    ./*) [ -f "/${f#./}" ] && rm -f "/${f#./}" ;;
  esac
done < $L
apk del luci-theme-kucat 2>/dev/null || opkg remove luci-theme-kucat
rm -f /etc/rc.d/S99kucat
/etc/init.d/rpcd restart
rm -f /tmp/luci-indexcache*
rm -rf /tmp/luci-modulecache
echo "已卸载，配置 /etc/config/kucat 保留"
EOS
chmod +x /root/kucat-uninstall.sh
echo "卸载脚本 /root/kucat-uninstall.sh"

echo "--- 校验 ---"
if [ $PM = apk ]; then apk info -v | grep kucat
else opkg list-installed | grep kucat; fi
ubus list | grep kucat
wc -c /usr/lib/lua/luci/i18n/kucat-config.zh-cn.lmo
uci get luci.main.mediaurlbase
rm -rf $T
echo "完成，浏览器 Ctrl+F5 强刷"

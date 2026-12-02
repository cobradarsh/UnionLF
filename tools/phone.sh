#!/bin/bash
# tools/phone.sh: Noir Scroll on the phone, over USB SSH (host "iphone-root", RootHide).
#
#   status          the package, its files and its settings
#   install <deb>   install, then respring (UIKit apps load it when they next start)
#   loaded          which running processes have NoirScroll.dylib mapped (needs iwtdiag, see below)
#   remove          remove it, respring
#
# "loaded" uses deb_out/iwanttranslucent-1.0.0/iwtdiag (source iwanttranslucent/diag/iwtdiag.c).
set -u
SSH="ssh -o BatchMode=yes -o ConnectTimeout=20 iphone-root"
PKG=com.adarsh.noirscroll

case "${1:-}" in
  status)
    $SSH "dpkg-query -W -f='\${Package} \${Version} [\${Status}]\n' $PKG 2>/dev/null || echo '$PKG: not installed'; dpkg -L $PKG 2>/dev/null | grep -E 'dylib|plist|png'; cat /var/mobile/Library/Preferences/$PKG.plist 2>/dev/null | head -c 600; true" ;;
  install)
    deb="${2:?usage: phone.sh install <deb>}"
    [ -f "$deb" ] || { echo "no such file: $deb"; exit 1; }
    $SSH 'cat > /tmp/noirscroll.deb' < "$deb" || exit 1
    $SSH "dpkg -i /tmp/noirscroll.deb; rc=\$?; rm -f /tmp/noirscroll.deb; echo \"dpkg exit \$rc\"; dpkg -s $PKG | grep -E '^(Version|Status)'; killall -9 Preferences 2>/dev/null; exit \$rc" || exit 1
    echo "respringing..."
    $SSH 'sbreload' || true ;;
  loaded)
    tool="${2:-$(dirname "$0")/../../deb_out/iwanttranslucent-1.0.0/iwtdiag}"
    [ -f "$tool" ] || { echo "no such file: $tool"; exit 1; }
    $SSH 'cat > /tmp/iwtdiag && chmod 755 /tmp/iwtdiag' < "$tool" || exit 1
    $SSH "/tmp/iwtdiag 3 > /tmp/iwt.txt 2>&1; rm -f /tmp/iwtdiag; grep -i -B2 -A40 'noirscroll' /tmp/iwt.txt | head -80; rm -f /tmp/iwt.txt" ;;
  remove)
    $SSH "dpkg -r $PKG; sbreload" ;;
  *)
    sed -n '2,10p' "$0" ;;
esac

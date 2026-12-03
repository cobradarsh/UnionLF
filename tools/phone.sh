#!/bin/bash
# tools/phone.sh — Clear All on the phone, over USB SSH (host "iphone-root", RootHide).
#
#   status               is the package installed, is the app registered, the last log lines
#   install <deb>        copy the package over, dpkg -i (its postinst registers the app), respring
#   remove               dpkg -r com.adarsh.clearall, respring
#   log [n]              the last n lines of ClearAll.log (default 30)
#   test on|off          the test-command marker (read when SpringBoard starts: respring after changing it)
#   run <line> [<line>…] run test command lines in order (see the top of ClearAllDebug.m); needs "test on"
#   fetch <name> <dir>   copy the picture made by "shot <name>" into <dir>, then delete it on the phone
#
# The SSH shell sees the jailbreak root as /; SpringBoard's log folder is on the real file system, /rootfs.
set -u
SSH="ssh -o BatchMode=yes -o ConnectTimeout=20 iphone-root"
LOGS=/rootfs/var/mobile/Library/Logs

case "${1:-}" in
  status)
    $SSH "dpkg-query -W -f='\${Package} \${Version} [\${Status}]\n' com.adarsh.clearall 2>/dev/null || echo 'not installed'; ls -la /Library/MobileSubstrate/DynamicLibraries/ | grep -i clearall; ls /Applications/ClearAllApp.app 2>/dev/null | tr '\n' ' '; echo; uicache -l 2>/dev/null | grep -i clearall; ls $LOGS/clearall_test 2>/dev/null && echo 'test commands: on'; cat $LOGS/ClearAll.boot 2>/dev/null | sed 's/^/boot count: /'; tail -n 6 $LOGS/ClearAll.log 2>/dev/null; true" ;;
  install)
    deb="${2:?usage: phone.sh install <deb>}"
    [ -f "$deb" ] || { echo "no such file: $deb"; exit 1; }
    $SSH 'cat > /tmp/clearall.deb' < "$deb" || exit 1
    $SSH 'dpkg -i /tmp/clearall.deb; rc=$?; rm -f /tmp/clearall.deb; echo "dpkg exit $rc"; dpkg -s com.adarsh.clearall | grep -E "^(Version|Status)"; exit $rc' || exit 1
    echo "respringing…"
    $SSH 'sbreload' || true ;;
  remove)
    $SSH 'dpkg -r com.adarsh.clearall; sbreload' ;;
  log)
    $SSH "tail -n ${2:-30} $LOGS/ClearAll.log" ;;
  test)
    case "${2:-}" in
      on)  $SSH "touch $LOGS/clearall_test && chown mobile:mobile $LOGS/clearall_test && echo 'marker on: respring for it to count'" ;;
      off) $SSH "rm -f $LOGS/clearall_test $LOGS/clearall_cmd.txt && echo 'marker off: respring for it to count'" ;;
      *)   echo "usage: phone.sh test on|off" ;;
    esac ;;
  run)
    shift
    [ $# -gt 0 ] || { echo "usage: phone.sh run <line> [<line>…]"; exit 1; }
    printf '%s\n' "$@" | $SSH "cat > $LOGS/clearall_cmd.tmp && chown mobile:mobile $LOGS/clearall_cmd.tmp && mv $LOGS/clearall_cmd.tmp $LOGS/clearall_cmd.txt" ;;
  fetch)
    name="${2:?usage: phone.sh fetch <name> <dir>}"; dir="${3:?usage: phone.sh fetch <name> <dir>}"
    mkdir -p "$dir"
    $SSH "cat $LOGS/clearall_$name.jpg" > "$dir/clearall_$name.jpg" && $SSH "rm -f $LOGS/clearall_$name.jpg"
    ls -la "$dir/clearall_$name.jpg" ;;
  *)
    sed -n '2,13p' "$0" ;;
esac

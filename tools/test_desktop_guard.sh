#!/bin/bash
# test_desktop_guard.sh [desktop-on.sh]: the crash-loop guard inside desktop-on.sh, run against stand-in commands (no sudo, no real process touched)
cd "$(dirname "$0")/.."; F=${1:-config/desktop-on.sh}; W=$(mktemp -d); trap 'rm -rf "$W"' EXIT; export W; bad=0
awk "/^cat > .*guard.sh.* <<'EOF'/{p=1;next} p&&/^EOF\$/{exit} p" "$F" | sed 's/seq 1 600/seq 1 90/' > "$W/guard.sh"; [ -s "$W/guard.sh" ] || { echo "FAIL no guard in $F"; exit 1; }
# one "sleep" is one tick; plan: "<tick> <runs> <pid or ->"
sleep() { [ "$1" = 1 ] || return 0; echo $(($(cat "$W/t") + 1)) > "$W/t"; }
now() { awk -v t="$(cat "$W/t")" '$1<=t{r=$2;p=$3} END{print r, p}' "$W/plan"; }
launchctl() { set -- $(now); [ -e "$W/nolaunchctl" ] || printf '\tstate = running\n\truns = %s\n\tpid = 1\n' "$1"; }
pgrep() { set -- $(now); [ "$2" = - ] || echo "$2"; }
sysctl() { case "$*" in "-w debug.nvaccelfb=0") [ "$(cat "$W/t")" -lt "$(cat "$W/failuntil" 2>/dev/null || echo 0)" ] || echo 0 > "$W/fb";; *"-n debug.nvaccelfb"|*"-n debug.nvaccel_iop") cat "$W/fb";; esac; }
ioreg() { echo NMXAccel; }
export -f sleep now launchctl pgrep sysctl ioreg
t() { # t <name> <disarmed 0|1> <latest tick of the disarm> <number of starts logged>
  echo 0 > "$W/t"; echo 1 > "$W/fb"; rm -f "$W/g" "$W/counters.log"; bash "$W/guard.sh" "$W/g" > /dev/null 2>&1
  d=0; grep -q 'verified disarmed' "$W/g" && d=1; n=$(grep -c 'WindowServer start #' "$W/g"); k=$(cat "$W/t")
  if [ $d = "$2" ] && { [ $d = 0 ] || [ "$k" -le "$3" ]; } && [ "$n" = "$4" ]; then echo "PASS $1"; else echo "FAIL $1 (disarmed $d at tick $k, $n starts)"; bad=1; fi; }
printf '0 2 100\n' > "$W/plan"; t "a steady WindowServer is left alone" 0 0 0
printf '0 2 -\n10 3 -\n20 4 -\n30 5 -\n' > "$W/plan"; t "a crash loop of half-second lives is ended by the second restart" 1 22 2
printf '0 2 100\n12 3 101\n' > "$W/plan"; t "one more start (the loginwindow repair) is allowed" 0 0 1
printf '0 2 100\n30 3 101\n60 4 102\n' > "$W/plan"; t "two starts far apart are allowed" 0 0 2
printf '0 2 100\n30 3 101\n60 4 102\n80 5 103\n' > "$W/plan"; t "three starts are not" 1 82 3
echo 60 > "$W/failuntil"; printf '0 2 100\n30 3 101\n44 4 102\n' > "$W/plan"; t "switches that cannot be turned off at first are tried again" 1 61 2; rm "$W/failuntil"
touch "$W/nolaunchctl"; printf '0 2 100\n12 3 101\n24 4 102\n60 5 103\n' > "$W/plan"; t "without launchctl it still counts pids" 1 26 2
exit $bad

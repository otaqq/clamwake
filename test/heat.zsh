#!/bin/zsh
# Tests of the heat guard: runs the real clamwaked with stand-ins for pmset, ioreg, powermetrics, route and arp, so
# it needs neither root nor a Mac. Run: test/heat.zsh
# Like the real one, the pmset here refuses sleepnow while disablesleep is 1.
HERE=${0:A:h}
T=$(mktemp -d); mkdir $T/bin
trap 'kill $pid 2>/dev/null; rm -rf $T' EXIT
failures=0 pid=

cat > $T/bin/pmset <<'S'
#!/bin/sh
cd "$T" || exit 1
case "$*" in
  "-g pslog") exec sleep 1000;;
  "-g ps") echo "Now drawing from 'AC Power'"; echo " -InternalBattery-0 100%; charged";;
  "-g") echo " SleepDisabled $(cat disabled)";;
  "-a disablesleep "*) echo "$3" > disabled;;
  sleepnow)
    if [ "$(cat disabled)" = 1 ] || [ -e refuse ]; then echo "Unable to sleep system: error 0xe00002e2"; exit 1; fi
    echo slept >> slept;;
esac
S
print -r -- '#!/bin/sh
echo "\"AppleClamshellState\" = $(cat "$T/lid")"' > $T/bin/ioreg
print -r -- '#!/bin/sh
echo "Current pressure level: $(cat "$T/level")"' > $T/bin/powermetrics
print -r -- '#!/bin/sh
echo "gateway: 192.0.2.1"' > $T/bin/route
print -r -- '#!/bin/sh
echo "? (192.0.2.1) at 0:0:5e:0:53:1 on en0"' > $T/bin/arp
chmod +x $T/bin/*
export T PATH=$T/bin:$PATH CLAMWAKE_CONF=$T/conf CLAMWAKE_VAR=$T/var CLAMWAKE_LOG=$T/log

start() {                   # mode, pressure level, lid closed (Yes|No), extra settings
  rm -rf $T/{var,log,slept,refuse}; mkdir $T/var
  print $1 > $T/var/mode; print $2 > $T/level; print $3 > $T/lid; print 0 > $T/disabled
  print -l tick=1 thermal_check=1 thermal_clear=2 ${@[4,-1]} > $T/conf
  $HERE/../libexec/clamwaked & pid=$!
}
stop() { kill $pid; wait $pid 2>/dev/null; pid=; }
within() {                  # seconds, then a condition: 0 as soon as it holds
  local end=$(( SECONDS + $1 )); shift
  until eval "$@"; do (( SECONDS < end )) || return 1; sleep 0.2; done
}
ok() { if eval "$2"; then print "ok    $1"; else print "FAIL  $1"; sed 's/^/        /' $T/log; (( failures++ )); fi; }
awake='[[ $(<$T/disabled) == 1 ]]' normal='[[ $(<$T/disabled) == 0 ]]' slept='[[ -s $T/slept ]]'
tripped='grep -qs ", tripped" $T/log'

start auto Heavy Yes
within 5 $awake; sleep 3
ok "auto: Heavy does not trip" "$awake && ! $tripped"
print Trapping > $T/level
ok "auto: Trapping trips and the Mac really sleeps" "within 6 '$slept' && $normal"
sleep 3
ok "sleepnow runs once per trip" '[[ $(<$T/slept) == slept ]]'
print Nominal > $T/level
ok "Nominal long enough: awake again" "within 8 '$awake'"
stop
ok "stopping sets disablesleep 0" "$normal"

start on Heavy Yes
ok "on: Heavy trips and the Mac really sleeps" "within 6 '$slept' && $normal"
stop

start on Heavy Yes thermal_trip_on=Trapping
within 5 $awake; sleep 3
ok "on: thermal_trip_on is read" "$awake && ! $tripped"
stop

start auto Heavy Yes thermal_trip=Heavy
ok "auto: thermal_trip is read" "within 6 '$slept'"
stop

start auto Trapping Yes
touch $T/refuse
within 6 $tripped; sleep 3
ok "a refused sleepnow is logged once" '(( $(grep -c "sleepnow failed" $T/log) == 1 ))'
rm $T/refuse
ok "and tried again" "within 5 '$slept'"
stop

start auto Trapping No
within 6 $tripped; sleep 2
ok "lid open: trips without sleepnow" "$normal && ! $slept"
stop

(( failures )) && { print "$failures failed"; exit 1; }
print "all passed"

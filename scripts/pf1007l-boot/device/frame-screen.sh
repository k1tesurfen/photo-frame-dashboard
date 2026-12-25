#!/system/bin/sh
# Night mode: turn the screen off at SCREEN_OFF (24 h time, HH:MM, in the frame's time zone), as if
# someone pressed the power button. The button turns it back on.
# With SCREEN_ON set as well, the screen also comes back on at SCREEN_ON, and a screen woken by the
# button in between goes off again after SCREEN_IDLE minutes without a touch. A screen turned off
# by hand during the day stays off until the button (or the next SCREEN_ON).
# With the screen off Android lets the CPU suspend, and this loop and the page would stop with it
# (only a USB data connection kept it awake in testing; waking from suspend is untested on this
# frame). So the script holds a kernel wake lock: the CPU and Wi-Fi stay up as during the day, and
# the page is current as soon as the screen comes on.
CONF=/data/local/frame-boot.conf
[ -r $CONF ] && . $CONF
# Local time needs these; init sets them for services, but not every shell has them.
export ANDROID_ROOT=${ANDROID_ROOT:-/system} ANDROID_DATA=${ANDROID_DATA:-/data}

# HH:MM -> minutes after midnight. Strip leading zeros so 08 and 09 are not read as octal.
minutes() {
    h=${1%%:*}
    m=${1#*:}
    h=${h#0}
    m=${m#0}
    echo $((${h:-0} * 60 + ${m:-0}))
}
case "$SCREEN_OFF$SCREEN_ON" in
    *[!0-9:]*) log -t frame-screen "bad SCREEN_OFF/SCREEN_ON ($SCREEN_OFF, $SCREEN_ON), not running"; exit 0 ;;
esac
[ -n "$SCREEN_OFF" ] || exit 0
off=$(minutes "$SCREEN_OFF")
on=
[ -n "$SCREEN_ON" ] && on=$(minutes "$SCREEN_ON")
idle=$((${SCREEN_IDLE:-5} * 60000))
if [ "$off" = "$on" ]; then
    log -t frame-screen "SCREEN_OFF equals SCREEN_ON, not running"
    exit 0
fi

awake() { dumpsys power | grep -q 'mWakefulness=Awake'; }
# Milliseconds since the last touch or wake, from "mLastUserActivityTime=... (N ms ago)".
idle_ms() {
    a=$(dumpsys power | grep -m1 'mLastUserActivityTime=')
    a=${a##*\(}
    echo ${a%% ms ago*}
}

echo frame-screen > /sys/power/wake_lock
if [ -z "$on" ]; then
    # Off only: act once when the clock passes SCREEN_OFF. Each pass of the loop takes a little
    # over 60 s, so compare with the previous reading instead of waiting for an exact minute.
    log -t frame-screen "screen off daily at $SCREEN_OFF"
    prev=
    while true; do
        sleep 60
        [ "$(date +%Y)" -ge 2025 ] || continue
        now=$(minutes "$(date +%H:%M)")
        # Ignore clock jumps of more than 5 minutes (time set by frame-timesync.sh after a power
        # cut): passing SCREEN_OFF that way is not the evening arriving.
        step=$(((now - ${prev:-$now} + 1440) % 1440))
        if [ -n "$prev" ] && [ $step -ge 1 ] && [ $step -le 5 ]; then
            if [ $prev -lt $now ]; then
                [ $off -gt $prev ] && [ $off -le $now ] && hit=1 || hit=0
            else
                [ $off -gt $prev ] || [ $off -le $now ] && hit=1 || hit=0
            fi
            [ $hit = 1 ] && awake && input keyevent 223 && log -t frame-screen "screen off ($SCREEN_OFF)"
        fi
        prev=$now
    done
fi
log -t frame-screen "night mode $SCREEN_OFF-$SCREEN_ON, screen off again after ${SCREEN_IDLE:-5} min idle"
last=
while true; do
    sleep 60
    # After a power cut the clock may still be in 1969 until frame-timesync.sh sets it.
    [ "$(date +%Y)" -ge 2025 ] || continue
    now=$(minutes "$(date +%H:%M)")
    if [ $off -lt $on ]; then
        [ $now -ge $off ] && [ $now -lt $on ] && night=1 || night=0
    else
        [ $now -ge $off ] || [ $now -lt $on ] && night=1 || night=0
    fi
    if [ "$night" = 1 ]; then
        if [ "$last" = 0 ]; then
            awake && input keyevent 223 && log -t frame-screen "night: screen off"
        elif awake && [ "$(idle_ms)" -ge $idle ] 2> /dev/null; then
            # Woken at night (button, or a boot at night) and left alone.
            input keyevent 223 && log -t frame-screen "night: screen off again after idle"
        fi
    elif [ "$last" = 1 ]; then
        awake || { input keyevent 224 && log -t frame-screen "day: screen on"; }
    fi
    last=$night
done

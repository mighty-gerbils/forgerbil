#!/bin/sh
# only when it goes, not when a newer one comes. /var/lib/forgerbil and the user stay: that is what people have written
case "$1" in upgrade|1) exit 0;; esac
[ ! -d /run/systemd/system ] || systemctl disable --now forgerbil 2>/dev/null || true
[ ! -x /sbin/rc-service ] || rc-service forgerbil stop 2>/dev/null || true

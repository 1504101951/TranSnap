#!/bin/zsh
D=${0:A:h}
[ $# -gt 0 ] || { print "用法: record.sh 场景... （a b c d e f1 f2 g h）"; exit 1 }
for s in "$@"; do
    "$D/out/bin/demo" "$s" "$D" || exit $?
    sleep 1
done

#!/bin/zsh
D=${0:A:h}
[ $# -gt 0 ] || { print "用法: record.sh 场景... （a b c d e f1 f2 g h）"; exit 1 }
exec "$D/out/bin/demo" "$1" "$D" "${@:2}"

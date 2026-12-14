#!/bin/sh
# 首次构建 kerf：用 mortisec 直接编出 build/kerf
# 之后 kerf build 走自身构建；门禁仍保留这条路径，自举失败时可恢复
set -e
ROOT=$(cd "$(dirname "$0")" && pwd)
MORTISE=${MORTISE_ROOT:-}
if [ -z "$MORTISE" ] && [ -d "$ROOT/../mortise" ]; then
    MORTISE=$(cd "$ROOT/../mortise" && pwd)
fi
MORTISEC=${KERF_MORTISEC:-$MORTISE/compiler/build/mortisec}
STDLIB=${KERF_STDLIB:-$MORTISE/stdlib/mortise}
if [ ! -x "$MORTISEC" ]; then
    echo "错误：mortisec 不可执行：$MORTISEC" >&2
    exit 1
fi
if [ ! -d "$STDLIB" ]; then
    echo "错误：标准库目录缺失：$STDLIB" >&2
    exit 1
fi
mkdir -p "$ROOT/build/bin"
"$MORTISEC" --elf --no-gc --stdlib "$STDLIB" "$ROOT"/src/*.mortise -o "$ROOT/build/bin/kerf"
chmod +x "$ROOT/build/bin/kerf"
echo "构建完成：$ROOT/build/bin/kerf"

#!/bin/sh
# kerf 端到端回归：临时目录里跑完整命令集
# 依赖：已构建的 mortisec（KERF_MORTISEC）与标准库（KERF_STDLIB），缺省取 ../mortise
# 输出：每条用例 PASS / FAIL，结尾汇总；有失败退出码 1

ROOT=$(cd "$(dirname "$0")/.." && pwd)
MORTISE=${MORTISE_ROOT:-$(cd "$ROOT/../mortise" 2>/dev/null && pwd)}
export KERF_MORTISEC=${KERF_MORTISEC:-$MORTISE/compiler/build/mortisec}
export KERF_STDLIB=${KERF_STDLIB:-$MORTISE/stdlib/mortise}
KERF=$ROOT/build/bin/kerf

fail=0
pass=0

ok() {
    pass=$((pass + 1))
    echo "PASS(kerf): $1"
}

bad() {
    fail=$((fail + 1))
    echo "FAIL(kerf): $1"
}

expect_exit() {
    name=$1
    want=$2
    got=$3
    if [ "$got" = "$want" ]; then ok "$name"; else bad "$name（退出码 $got，期望 $want）"; fi
}

expect_has() {
    name=$1
    needle=$2
    file=$3
    if grep -q "$needle" "$file" 2>/dev/null; then ok "$name"; else bad "$name（输出缺 '$needle'）"; fi
}

"$ROOT/bootstrap.sh" >/dev/null 2>&1 || { echo "FAIL(kerf): 自举构建失败"; exit 1; }

WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
cd "$WORK" || exit 1

# ---- new / init ----
"$KERF" new hello > out.txt 2>&1
expect_exit "new 退出码 0" 0 $?
[ -f hello/kerf.json ] && ok "new 生成清单" || bad "new 未生成清单"
[ -f hello/src/main.mortise ] && ok "new 生成入口" || bad "new 未生成入口"

mkdir plain
cd plain
"$KERF" init > ../init.txt 2>&1
expect_exit "init 退出码 0" 0 $?
[ -f kerf.json ] && ok "init 生成清单" || bad "init 未生成清单"
cd ..

# ---- build / run / 增量 ----
cd hello
"$KERF" build > ../build1.txt 2>&1
expect_exit "build 退出码 0" 0 $?
[ -x build/kerf/dev/host/hello ] && ok "build 产出 ELF" || bad "build 未产出 ELF"
"$KERF" run > ../run.txt 2>&1
expect_exit "run 退出码 0" 0 $?
expect_has "run 输出" "hello from hello" ../run.txt
"$KERF" build > ../build2.txt 2>&1
expect_exit "二次 build 退出码 0" 0 $?
if grep -q "编译" ../build2.txt; then bad "二次 build 重编（指纹失效）"; else ok "二次 build 跳过编译"; fi
printf '\n/* 指纹变化 */\n' >> src/main.mortise
"$KERF" build > ../build3.txt 2>&1
if grep -q "编译" ../build3.txt; then ok "源文件内容变化后重编"; else bad "源文件内容变化后未重编"; fi
"$KERF" check > ../check.txt 2>&1
expect_exit "check 退出码 0" 0 $?
expect_has "check 通过" "检查通过" ../check.txt
"$KERF" metadata > ../meta.txt 2>&1
expect_exit "metadata 退出码 0" 0 $?
expect_has "metadata 格式" "kerf-metadata/1" ../meta.txt
"$KERF" clean > /dev/null 2>&1
"$KERF" build --json > ../jsonbuild.txt 2>&1
expect_exit "--json build 退出码 0" 0 $?
expect_has "--json 单元开始" "unit-start" ../jsonbuild.txt
expect_has "--json 结束事件" "finished" ../jsonbuild.txt
"$KERF" doctor > ../doctor.txt 2>&1
expect_exit "doctor 退出码 0" 0 $?
expect_has "doctor 通过" "检查通过" ../doctor.txt
"$KERF" clean > ../clean.txt 2>&1
expect_exit "clean 退出码 0" 0 $?
[ -d build/kerf ] && bad "clean 未删除构建目录" || ok "clean 删除构建目录"

# ---- 语义错误：诊断带文件与行号 ----
cat > src/main.mortise <<'EOF'
package hello;

namespace main;

s32 main(char** args) {
    s32 x = "str";
    return x;
}
EOF
"$KERF" build > ../bad.txt 2>&1
expect_exit "语义错误退出码 1" 1 $?
expect_has "语义错误带文件" "src/main.mortise:" ../bad.txt

# ---- 清单错误 ----
cd ..
mkdir badman
cat > badman/kerf.json <<'EOF'
{
  "schema": 1,
  "package": { "name": "badman" },
  "targets": { "bin": [ { "name": "badman", "sources": ["src/main.mortise"] } ] },
  "unknownField": true
}
EOF
cd badman
"$KERF" build > ../badman.txt 2>&1
expect_exit "未知字段退出码 2" 2 $?
expect_has "未知字段报错" "未知字段" ../badman.txt
cd ..

# ---- 依赖：path 依赖构建与运行 ----
mkdir dep
cd dep
mkdir -p greet/src app/src
cat > greet/kerf.json <<'EOF'
{
  "schema": 1,
  "package": { "name": "greet", "version": "0.1.0" },
  "targets": { "lib": [ { "name": "greet", "sources": ["src/greet.mortise"] } ] },
  "dependencies": {}
}
EOF
cat > greet/src/greet.mortise <<'EOF'
package greet;

namespace lib;

public char[] greeting() { return "来自依赖"; }
EOF
cat > app/kerf.json <<'EOF'
{
  "schema": 1,
  "package": { "name": "app", "version": "0.1.0" },
  "targets": { "bin": [ { "name": "app", "sources": ["src/main.mortise"] } ] },
  "dependencies": { "greet": { "path": "../greet" } }
}
EOF
cat > app/src/main.mortise <<'EOF'
package app;

namespace main;

import greet.lib::*;
import mortise.io.stdio::*;

s32 main(char** args) {
    println(greeting());
    return 0;
}
EOF
cd app
"$KERF" run > ../../dep.txt 2>&1
expect_exit "依赖项目 run 退出码 0" 0 $?
expect_has "依赖项目输出" "来自依赖" ../../dep.txt

# add：写入依赖条目
"$KERF" add greet --path ../greet > ../../add.txt 2>&1
expect_exit "add 退出码 0" 0 $?
expect_has "add 写入清单" "greet" kerf.json
cd ../..

# ---- 未声明依赖 ----
cd dep/app
cat > kerf.json <<'EOF'
{
  "schema": 1,
  "package": { "name": "app", "version": "0.1.0" },
  "targets": { "bin": [ { "name": "app", "sources": ["src/main.mortise"] } ] },
  "dependencies": {}
}
EOF
"$KERF" build > ../../missing.txt 2>&1
expect_exit "未声明依赖退出码 3" 3 $?
expect_has "未声明依赖报错" "未声明的依赖" ../../missing.txt
cd ../..

# ---- 依赖环 ----
mkdir -p cyc/a/src cyc/b/src
cat > cyc/a/kerf.json <<'EOF'
{
  "schema": 1,
  "package": { "name": "ca" },
  "targets": { "lib": [ { "name": "ca", "sources": ["src/a.mortise"] } ] },
  "dependencies": { "cb": { "path": "../b" } }
}
EOF
cat > cyc/b/kerf.json <<'EOF'
{
  "schema": 1,
  "package": { "name": "cb" },
  "targets": { "lib": [ { "name": "cb", "sources": ["src/b.mortise"] } ] },
  "dependencies": { "ca": { "path": "../a" } }
}
EOF
printf 'package ca;\nnamespace x;\n' > cyc/a/src/a.mortise
printf 'package cb;\nnamespace y;\n' > cyc/b/src/b.mortise
cd cyc/a
"$KERF" build > ../../cycle.txt 2>&1
expect_exit "依赖环退出码 3" 3 $?
expect_has "依赖环报错" "依赖环" ../../cycle.txt
cd ../..

# ---- 多 bin 目标：并行调度 ----
mkdir -p multi/src
cat > multi/kerf.json <<'EOF'
{
  "schema": 1,
  "package": { "name": "kmulti", "version": "0.1.0" },
  "build": { "target": "host", "gc": true },
  "targets": { "bin": [
    { "name": "a", "sources": ["src/a.mortise"] },
    { "name": "b", "sources": ["src/b.mortise"] }
  ] },
  "dependencies": {}
}
EOF
cat > multi/src/a.mortise <<'EOF'
package kmulti;
namespace binA;
import mortise.io.stdio::*;
s32 main(char** args) { println("A"); return 0; }
EOF
cat > multi/src/b.mortise <<'EOF'
package kmulti;
namespace binB;
import mortise.io.stdio::*;
s32 main(char** args) { println("B"); return 0; }
EOF
cd multi
"$KERF" build -j 2 > ../multi.txt 2>&1
expect_exit "多 bin 构建退出码 0" 0 $?
[ -x build/kerf/dev/host/a ] && [ -x build/kerf/dev/host/b ] && ok "多 bin 产出两个 ELF" || bad "多 bin 产物缺失"
"$KERF" run > ../multirun.txt 2>&1
expect_exit "多 bin run 退出码 0" 0 $?
expect_has "多 bin run 取第一个目标" "A" ../multirun.txt
cd ..

# ---- test：用例发现、stdin/stdout、期望退出码 ----
mkdir -p tsuite/src tsuite/tests
cat > tsuite/kerf.json <<'EOF'
{
  "schema": 1,
  "package": { "name": "tsuite", "version": "0.1.0" },
  "build": { "target": "host", "gc": true },
  "targets": {
    "bin": [ { "name": "app", "sources": ["src/main.mortise"] } ],
    "lib": [ { "name": "core", "sources": ["src/core.mortise"] } ]
  },
  "dependencies": {}
}
EOF
cat > tsuite/src/core.mortise <<'EOF'
package tsuite;

namespace core;

public s32 add(s32 a, s32 b) { return a + b; }
EOF
cat > tsuite/src/main.mortise <<'EOF'
package tsuite;

namespace appmain;

import tsuite.core::*;
import mortise.io.stdio::*;

s32 main(char** args) {
    println(add(1, 2));
    return 0;
}
EOF
cat > tsuite/tests/add.mortise <<'EOF'
package tsuite.t;

namespace addtest;

import tsuite.core::*;

s32 main(char** args) {
    if (add(2, 3) != 5) return 1;
    return 0;
}
EOF
printf '0\n' > tsuite/tests/add.mortise.exit
cat > tsuite/tests/want7.mortise <<'EOF'
package tsuite.t;

namespace want7;

s32 main(char** args) { return 7; }
EOF
printf '7\n' > tsuite/tests/want7.mortise.exit
cat > tsuite/tests/print.mortise <<'EOF'
package tsuite.t;

namespace printtest;

import mortise.io.stdio::*;

s32 main(char** args) {
    println("hi");
    return 0;
}
EOF
printf 'hi\n' > tsuite/tests/print.mortise.out
cat > tsuite/tests/stdin.mortise <<'EOF'
package tsuite.t;

namespace stdintest;

import mortise.io.stdio::*;

s32 main(char** args) {
    char[] buf = new char[64];
    s32 n = readLine(buf);
    if (n <= 0) return 1;
    s32 i = 0;
    while (i < n) { print(buf[i]); i = i + 1; }
    newline();
    return 0;
}
EOF
printf 'hello\n' > tsuite/tests/stdin.mortise.in
printf 'hello\n' > tsuite/tests/stdin.mortise.out
cd tsuite
"$KERF" test > ../tsuite.txt 2>&1
expect_exit "test 全部通过退出码 0" 0 $?
expect_has "test 统计" "测试 4/4 通过" ../tsuite.txt
cat > tests/fail.mortise <<'EOF'
package tsuite.t;

namespace failtest;

s32 main(char** args) { return 3; }
EOF
printf '0\n' > tests/fail.mortise.exit
"$KERF" test > ../tfail.txt 2>&1
expect_exit "test 有用例失败退出码 1" 1 $?
expect_has "test 报出用例名" "tests/fail" ../tfail.txt
expect_has "test 报出期望退出码" "退出码 3" ../tfail.txt
cd ..

# ---- 用法错误 ----
"$KERF" unknown > unknown.txt 2>&1
expect_exit "未知命令退出码 2" 2 $?
expect_has "未知命令报错" "未知命令" unknown.txt

# ---- 自举：kerf 构建自身 ----
cd "$ROOT"
rm -rf build/kerf/dev
"$KERF" build > "$WORK/self.txt" 2>&1
expect_exit "自举构建退出码 0" 0 $?
if [ -x build/kerf/dev/host/kerf ]; then ok "自举产物存在"; else bad "自举产物缺失"; fi
if ./build/kerf/dev/host/kerf version > "$WORK/selfver.txt" 2>&1; then ok "自举产物可运行"; else bad "自举产物不可运行"; fi
cd "$WORK"

echo "----"
echo "kerf 端到端：$pass PASS / $fail FAIL"
[ "$fail" = 0 ] || exit 1
exit 0

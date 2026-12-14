# Kerf

Mortise 项目的构建驱动：清单解析、依赖图、并行调用 `mortisec`、指纹增量、诊断渲染

状态：v0.1（单包、path 依赖、host 目标、bin 目标）
实现语言：Mortise；编译器 = 仓库外的 `mortisec`

## 构建

```sh
./bootstrap.sh                 # 用 mortisec 直接编出 build/bin/kerf
```

`bootstrap.sh` 定位工具链的顺序：`KERF_MORTISEC` / `KERF_STDLIB` 环境变量 → `../mortise/compiler/build/mortisec` 与 `../mortise/stdlib/mortise`

## 命令

| 命令 | 行为 |
| --- | --- |
| `kerf new <名字>` | 生成 bin 项目骨架（清单 + src/main.mortise + .gitignore） |
| `kerf init` | 当前目录生成清单与 src/（已存在则报错） |
| `kerf build` | 构建全部 bin 目标；`-p` 选包 |
| `kerf run [参数...]` | 构建后运行 bin，退出码透传（信号 → 128+signo） |
| `kerf check` | 只跑 `mortisec --check --diagnostics-json` |
| `kerf test` | 编译并运行 `tests/**/*.mortise`；期望值见下 |
| `kerf clean` | 删除 build/kerf |
| `kerf doctor` | 检查清单、工具链、标准库、构建目录、依赖 |
| `kerf metadata` | 输出项目图 JSON（`kerf-metadata/1`） |
| `kerf add <依赖> --path <目录>` | 写入 path 依赖 |

全局选项：`--manifest-path` `-j <并发>` `-p <包>` `--target <host|tenon>` `--profile <dev|release>` `--json` `--verbose` `--quiet`

退出码：0 成功 / 1 构建失败 / 2 用法或清单错误 / 3 依赖解析错误

## 清单

```json
{
  "schema": 1,
  "package": { "name": "hello", "version": "0.1.0", "edition": "2026", "license": "Apache-2.0" },
  "build": { "target": "host", "opt": true, "gc": true, "debug": false, "boundsCheck": false, "warnings": true },
  "targets": {
    "bin": [ { "name": "hello", "sources": ["src/main.mortise"] } ],
    "lib": []
  },
  "dependencies": { "greet": { "path": "../greet" } }
}
```

规则：

- `schema` 必须是 1；未知字段报错
- `targets.bin` 的源文件必须含 `main`；`targets.lib` 不得含 `main`
- `dependencies` 的键 = 依赖包名，值只有 `path`（相对当前清单目录）
- 依赖包不得含 bin 目标；依赖环、包名冲突都是依赖解析错误
- 缺省值集中在 `src/manifest.mortise`：target=host、opt=true、gc=true、debug/boundsCheck/warnings=false

## 构建流程

1 读清单并校验
2 递归加载 path 依赖，构成包图（拒绝环与包名冲突）
3 扫描 import：`mortise.*` 视为标准库提供，其它前缀必须命中本包或某个依赖包名
4 组织单元：本包目标源文件 + 全部依赖源文件（v0.1 是整包源码合并，`mortisec --elf` 单单元直出 ELF）
5 `mortisec --check --diagnostics-json` 语义检查；有错误直接输出
6 计算指纹，命中则跳过编译
7 按 `-j` 并行执行 `mortisec --elf`，每个单元一组 stdout/stderr 日志
8 输出摘要；失败时回放日志

## 测试

用例来自 `<包根>/tests` 下的 `*.mortise`（排除已声明的目标源文件）；每个用例的编译单元 = 用例文件 + 本包 lib 目标源文件 + 全部依赖源文件

| 文件 | 作用 |
| --- | --- |
| `<用例>.exit` | 期望退出码，缺省 0 |
| `<用例>.out` | 期望 stdout，逐字节比对 |
| `<用例>.in` | 标准输入 |

产物与日志写 `build/kerf/test/`；失败回放 stdout 与 stderr；`-j` 控制编译与运行的并发

## 指纹

输入：`mortisec --version` 全文、mortisec 二进制 SHA-256、标准库目录树 SHA-256、target / profile / 码生选项、源文件内容 SHA-256（按路径排序）、编译参数

产物：`build/kerf/<profile>/<target>/<单元>.json` 记录指纹、产物路径与源文件清单；指纹一致且产物存在 → 跳过

## 目录

```
bootstrap.sh      首次构建（产物 build/bin/kerf）
kerf.json         Kerf 自己的清单
src/main.mortise  入口与命令实现
src/cli.mortise   参数解析
src/text.mortise  字符串、路径、Text
src/fsutil.mortise 目录遍历、哈希、可执行文件查找
src/jdoc.mortise  jsondom 薄封装
src/manifest.mortise 清单加载与校验
src/graph.mortise 依赖图与 import 检查
src/plan.mortise  构建单元、命令行、指纹
src/exec.mortise  任务调度与构建锁
src/diag.mortise  诊断渲染
src/tcase.mortise 测试用例发现、编译、运行与比对
tests/run.sh      端到端回归
```

## 限制（v0.1）

- 只有 path 依赖；git / registry / lock 未实现
- 只有 host 目标；tenon 目标仅透传 `--target`
- 整包源码合并：依赖不走 `--obj` 分离编译，无外部 `ld`
- 每个单元全量编译；增量只到「整单元跳过」粒度
- 并发 kerf 由 `build/kerf/lock` 拒绝；跨机器/跨用户不适用
- `--json` 事件流只有 diagnostic / finished 两类

## 回归

```sh
./tests/run.sh     # 49 条端到端断言
```

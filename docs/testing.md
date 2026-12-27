# 测试与复现

在仓库根目录运行以下命令。用于 1.0.0 验证的工具链为 `moon 0.1.20261126`、`moonc v1.0.0-rc1+3c0520448`，native 目标还需要 C 编译器。首次同步依赖需要联网。常规 MoonBit 测试直接使用已提交的向量，不读本地 JSON，不需要安装 Python。

## 构建与回归

```sh
moon version --all
moon update
moon fmt --check
moon check --target all --deny-warn
moon build --target all --deny-warn
moon test --target all --deny-warn
moon test --target all --deny-warn --release
```

本地 native、wasm、wasm-gc、js 的两种构建模式均各通过 306 项测试。命令行和读写文件的示例仅构建 native，浏览器入口仅构建 js。[CI](../.github/workflows/ci.yml) 在 Ubuntu 上运行两种模式，在 Windows 上运行四后端调试测试及 native 命令行验收。

| 要复查的风险 | 在哪里看结果 |
| --- | --- |
| CRC 初值、检验值、切块、单比特翻转 | [crc](../crc) 及 [TM 帧](../tm/frame_test.mbt) |
| 超长包、非零版本、极端偏移和负长度 | [包](../packet/packet_test.mbt)、[十个读取入口](../examples/sample/offsets_test.mbt)和[显式时间布局](../timecode/layout_test.mbt) |
| 计数回绕、续段丢失与重组上限 | [序列](../packet/sequence_test.mbt)、[分段](../packet/segment_test.mbt)和[空续段](../packet/segment_wbtest.mbt) |
| 无效日期、闰秒、亚毫秒精度、超出 Int64 | [CUC](../timecode/cuc_test.mbt)、[CDS](../timecode/cds_test.mbt)和[CCS](../timecode/ccs_test.mbt) |
| 不合法的首头指针、残包、OID、跨信道交错和丢帧 | [提取器](../tm/extract_test.mbt)、[接收器](../tm/receiver_extract_test.mbt)、[流边界](../tm/stream_bounds_test.mbt) |
| 重叠或伪 ASM、失锁、截断和任意切块 | [同步性质测试](../deframer/stream_property_test.mbt)、[逐位搜索](../deframer/bit_test.mbt)和[流水线](../deframer/pipeline_test.mbt) |

用 `moon test timecode/cds_test.mbt --target wasm` 单独复跑一个文件。修改公共 API 或注释后执行 `moon info`、`moon fmt`，用 `git diff -- '*.mbti'` 检查签名变化。随机输入、边界与截断测试检查的是已覆盖的情况，不能证明所有未来输入均安全。

## 重建和校验向量

使用 Python 3.12 虚拟环境。Windows PowerShell 激活用 `.\.venv\Scripts\Activate.ps1`，Unix shell 用 `. .venv/bin/activate`。激活后执行

```sh
python -m pip install -r tools/requirements.txt
python -I tools/tmref.py selftest
python -I tools/gen_vectors.py --check
python -I tools/embed_vectors.py --check
```

两次 `--check` 分别检测参考算法到 JSON、JSON 到格式化 MoonBit 源码之间的差异。需要有意更新时，去掉两个 `--check` 顺序执行，检查 `git diff -- vectors packet timecode tm`，再跑四个后端。前一步依赖 [spacepackets 0.32.0](https://github.com/us-irs/spacepackets-py)（Apache-2.0），后一步只需 Python 标准库和 `moonfmt`。各表列顺序、整数精度注意事项与数量见[向量目录](../vectors/README.md)。

- 5 份 JSON 含 11 张表，共 5,025 行。每行可能包含多个帧或计数值。包头、整包、序列计数、部分 CDS 及 TM 帧使用 Python 参考实现作对照。
- CDS 参考向量限 1970 年及以后的七字节格式。早期日期、可选微秒与皮秒字段用手算边界检验。CUC 用整数运算，CCS 用 Python 公历换算。CUC 测试使用的 TAI 与 UTC 差值只适用于指定测试条件。
- TM 帧保留 20 条参考程序接受而本库拒绝的分歧样本，涉及版本、保留位、二级头和帧布局。以[条款对照](standards.md)解释差异。
- [tmref.py](../tools/tmref.py) 用独立的帧窗口模型生成 200 条拆包流。实际完整 124 条，有丢帧的 76 条。再用随机性质测试检查组帧与拆包的往返关系。

## 文件、命令行和浏览器

```sh
moon run examples/generate_sample --target native
git diff --exit-code -- examples/data/sample.tm
python -I tools/check_cli.py
moon build --target js
node examples/browser/check.mjs
```

第一条会重写合成样例。只想读样例时跳过前两条。CLI 脚本用单独进程验收文件、二进制 stdin 和退出码，逐行比较 [expected](../examples/data/sample.expected.jsonl)，还检查时间码、过滤、CRC 错误、噪声、截断和连续 5,000 帧。浏览器测试调用构建出的 ES 模块，另见[交互演示](demo.md)。

## 解帧吞吐

```sh
moon run examples/deframer_bench --target native --release --deny-warn
moon run examples/deframer_bench --target wasm --release --deny-warn
```

[基准程序](../examples/deframer_bench/main.mbt) 在计时前将 5,595 字节样例重复 2,048 次。只运行字节对齐的 Deframer，每次最多输入 65,536 字节，校验 FECF。每轮必须恰好锁定一次、取出 10,240 帧且无尾事件。生成样例、启动运行时、磁盘、TM 验收与拆包都在计时范围外。以字节数除以单调时钟记录的微秒数得到十进制 MB/s。

2026-12-27 在 Windows x64（10.0.26200）、Intel Core i9-11900K 上的实测值如下，均使用上文固定工具链。先预热一轮，再连续运行七轮。不同 CPU、工具链、系统负载与采集质量都会影响结果。

| 后端 | 七轮 MB/s，按测量顺序 | 中位数 MB/s |
| --- | --- | ---: |
| native | 124.70、122.27、121.71、123.38、120.27、123.94、122.56 | 122.56 |
| wasm（moonrun） | 60.84、59.70、62.02、62.77、61.27、60.13、63.55 | 61.27 |

## 安装冒烟验证

在仓库之外新建工程，照 [README 快速上手](../README.md#安装与快速上手) 安装指定版本。确认新工程的 `moon.mod` 含 `Mr-Shi123/moonccsds@1.0.0`，并且没有指向源码仓库的路径依赖。分别加上 `--target native`、`--target wasm`、`--target wasm-gc`、`--target js` 运行 `moon run cmd/main`，四次都应打印同一条 APID、序列号和包长。

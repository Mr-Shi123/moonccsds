# 差分测试向量

这里的五份 JSON 来自固定种子的 Python 生成器。每张表是一个数组，每行对应一条用例。字节串用小写十六进制表示，空串表示零字节。时间值可能超过 JavaScript 的安全整数范围，读取或改写时请使用支持精确整数的工具。

## 重新生成

在项目根目录执行。以下命令中的 `python` 指虚拟环境里的 Python，已用 Python 3.12.10 验证。

```sh
python -m pip install -r tools/requirements.txt
python -I tools/gen_vectors.py
python -I tools/embed_vectors.py
moon test --target all --deny-warn
```

第一步安装 [spacepackets 0.32.0](https://github.com/us-irs/spacepackets-py)（Apache-2.0）及其依赖。生成脚本用它构造空间包、序列计数、CDS 和 TM 帧，并用它的依赖 `fastcrc` 计算 FECF。CUC 由 Python 整数运算核对，CCS 由 `datetime` 核对，拆包由只用标准库的 [tmref.py](../tools/tmref.py) 独立实现。

嵌入脚本只需 Python 标准库和 MoonBit 工具链中的 `moonfmt`。它把 JSON 中的字节串写成 MoonBit 的 `b"\xHH…"` 字面量，格式化后输出到 `packet/`、`timecode/` 和 `tm/` 下的 `*_vectors_test.mbt`。这些源码随仓库保存，四个后端跑测试时均无需安装 Python 或读取 JSON。

## 只读检查

```sh
python -I tools/gen_vectors.py --check
python -I tools/embed_vectors.py --check
```

前者重新计算并比较 JSON，后者用现有 JSON 重新生成并比较 MoonBit 源码。缺少文件或内容不同都会返回非零退出码。原有的单项脚本仍可按各自的说明直接输出 MoonBit 文件，提交前请同时核对这两项。

## 表和列顺序

| 文件 | 表 | 条数 | 每行各列 |
| --- | --- | ---: | --- |
| [spacepacket.json](spacepacket.json) | `headers` | 1,000 | 主头、版本、类型、二级头标志、APID、序列标志、序列计数、数据长度字段 |
| 同上 | `packets` | 200 | 整包、版本、类型、二级头标志、APID、序列标志、序列计数、二级头字节数 |
| [seqcount.json](seqcount.json) | `runs` | 100 | 初始计数、依次取得的计数数组（共 3,911 个值） |
| [timecode.json](timecode.json) | `cds` | 1,000 | 时间码、CCSDS 日数、当日毫秒、Unix 毫秒、日期、时刻、年内日序 |
| 同上 | `cuc` | 500 | 时间码、整数与小数字节数、机构历元标志、任务位、整数秒、距历元毫秒和纳秒、Unix 毫秒和纳秒 |
| 同上 | `ccs` | 500 | 时间码、Unix 毫秒、Unix 纳秒、日期、年内日序 |
| [tm_frame.json](tm_frame.json) | `frames` | 1,000 | 帧、帧长、有无 FECF、参考实现解码摘要 |
| 同上 | `bad_crc` | 200 | 位翻转后的帧、帧长 |
| 同上 | `truncated` | 305 | 帧前缀、配置帧长、前缀字节数 |
| 同上 | `divergent` | 20 | 输入、配置帧长、有无 FECF、参考实现结果、本库预期错误 |
| [tm_extract.json](tm_extract.json) | `streams` | 200 | VCID、帧长、有无 FECF、二级头数据、OCF、所有帧、丢失帧下标、预期取回的非空闲包 |

时间表里的 `null` 表示结果超出有符号 64 位整数范围。CDS 只取参考实现能正确换算的七字节形式和 1970 年起的日期。CUC 采用 37 秒的 TAI 与 UTC 差值。

拆包表含 1,590 帧。下标从零开始，丢失的帧仍保留在原数组中。生成器对最后 80 条流尝试丢帧，其中 4 条只有一帧，按规则保留。因此完整到达的有 124 条，丢帧的有 76 条，共丢失 130 帧，预期取回 612 个包。

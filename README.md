# moonccsds

[![CI](https://github.com/Mr-Shi123/moonccsds/actions/workflows/ci.yml/badge.svg?branch=main)](https://github.com/Mr-Shi123/moonccsds/actions/workflows/ci.yml)
[![Mooncakes 0.4.0](https://img.shields.io/badge/Mooncakes-0.4.0-076d67)](https://mooncakes.io/docs/Mr-Shi123/moonccsds%400.4.0)
[![License Apache-2.0](https://img.shields.io/badge/License-Apache--2.0-3065a7)](https://github.com/Mr-Shi123/moonccsds/blob/main/LICENSE)

**简体中文** · [English](https://github.com/Mr-Shi123/moonccsds/blob/main/README.en.md) · [Mooncakes](https://mooncakes.io/docs/Mr-Shi123/moonccsds) · [版本记录](CHANGELOG.md)

从地面站采集的二进制字节流中找出 TM 遥测传输帧，按虚拟信道还原 CCSDS 空间包，再按任务约定读取时间码和应用数据。可用于离线分析、仿真回放和集成测试。核心库用 MoonBit 实现，支持 native、wasm、wasm-gc 和 js。

**0.4.0 迁移提示**　带可选子毫秒段的 CDS 现在按微秒或皮秒计数。旧版按二进制小数解释这两段。若曾用旧版写入此类时间码，请先核对数据来源和[换算说明](CHANGELOG.md)。七字节 CDS 不受影响。

## 安装与快速上手

以下步骤使用 `moonc v1.0.0-rc3+59b6157b9`。已有工程可在工程根目录从 `moon update` 开始。`moon add` 会一并解析 native 工具所需的 `moonbitlang/async`。

```sh
moon new telemetry_demo
cd telemetry_demo
moon update
moon add Mr-Shi123/moonccsds@0.4.0
```

将 `cmd/main/moon.pkg` 设为

```moonbit
import {
  "Mr-Shi123/moonccsds/packet",
}

pkgtype(kind: "executable")
```

将 `cmd/main/main.mbt` 设为

```moonbit
fn main {
  let header = @packet.PacketPrimaryHeader::new(apid=42, sequence_count=7)
  let wire = @packet.build_packet(header~, user_data=b"TEMP=21C")
  let (pkt, size) = @packet.parse_packet(wire[:])
  println("APID \{pkt.header.apid}, sequence \{pkt.header.sequence_count}, \{size} bytes")
}
```

执行 `moon run cmd/main`，预期输出 `APID 42, sequence 7, 14 bytes`。需要读取文件时，参见下文的命令行示例。更多用法见 [API 示例](#用法) 和[三个可复现演示](docs/demo.md)。

## 数据流与标准覆盖

```text
采集字节 → Deframer → FrameAcceptor → TmReceiver → 各虚拟信道的 PacketExtractor
            ASM / FECF    信道与布局      计数与丢帧       ↓ 完整空间包
                                                     PacketRouter → 应用数据
                                                       └─ 按任务约定读取时间码
仿真输入 → build_packet → TmFramer → 加入 ASM → 上述接收链
```

`TmPipeline` 连接解帧器与接收器。每条独立采集使用独立状态，流末调用 `finish()`。需要限制信道时用 `FrameAcceptor::new` 显式登记，未知信道默认拒收。分析未知来源的采集可用 `all_channels`。

| 功能 | 规范与条款 | 状态 |
| --- | --- | --- |
| 主头、整包编解码、序列计数、分段重组与 APID 分发 | [133.0-B-2](docs/standards-packet.md) §4.1–4.3、§5.2 | 已实现包处理，未实现完整 SPP 服务原语 |
| TM 帧、CRC-16/FECF、OID、帧验收、计数、拆包与模拟组帧 | [132.0-B-3](docs/standards-tm.md) §4.1–4.3、§5、附录 D | 已实现所列功能，部分管理策略由调用者配置 |
| CUC、CDS、CCS 时间码 | [301.0-B-4](docs/standards-time.md) §3.1–3.4、附录 A | 已实现编解码与换算，无自动闰秒表、ASCII 码 |
| 按字节或按位搜索 ASM、可选短序列去随机化 | [131.0-B-5](https://ccsds.org/Pubs/131x0b5.pdf) §9–10 | 已实现这些选项，支持无 ASM 的定长帧 |
| CLI 和本地文件预览 | [命令行](#命令行解码) · [浏览器](examples/browser/README.md) | native 命令行、js 浏览器示例 |

[逐条对照表](docs/standards.md)列出已校验、已实现、未实现和不适用的要求及证据。核心各包只用 `moonbitlang/core` 和本模块的子包，不读写文件或网络。`moonbitlang/async` 是模块声明的依赖，供 native 命令行与文件示例使用。

## 命令行解码

命令行、样例数据和浏览器示例都在源码仓库中。首次运行时，在新目录检出与安装版本相同的标签。

```sh
git clone --branch v0.4.0 --depth 1 https://github.com/Mr-Shi123/moonccsds.git
cd moonccsds
moon update
```

在仓库根目录运行。前两条命令按行输出 JSON，第三条打印汇总，最后一条只看 APID 42 的时间和载荷。

```sh
moon run cmd/moonccsds --target native -- packets examples/data/sample.tm --frame-length 1115
moon run cmd/moonccsds --target native -- frames examples/data/sample.tm --frame-length 1115
moon run cmd/moonccsds --target native -- stats examples/data/sample.tm --frame-length 1115 --pretty
moon run cmd/moonccsds --target native -- packets examples/data/sample.tm --frame-length 1115 --apid 42 --time cuc --payload hex
```

[样例](examples/data/sample.tm) 包含两个虚拟信道的 5 帧，其中 1 帧只含空闲数据。第一条命令输出 [6 行预期结果](examples/data/sample.expected.jsonl)。APID 43 的包长 1,513 字节，跨帧接收，`offset` 为最后一帧主头在文件中的起始位置 4480。最后一条命令解出的两段载荷分别是 `TEMP=21C` 和 `TEMP=22C` 的十六进制表示。

- 必填的 `--frame-length` 以字节计，含末尾的 FECF，不含 4 字节 ASM。没有相应字段时用 `--no-fecf` 或 `--no-asm`。无 ASM 时输入须从帧头开始。省略文件名或传 `-` 可读二进制标准输入。
- `frames` 输出验收通过的帧，`packets` 输出完整的非空闲包。用 `--scid`、`--vcid` 筛选信道，用 `--apid` 筛选包。`--max-packet-length` 限制含主头的整包长度。`--payload hex` 显示数据域，默认 `none`。`--pretty` 将每个 JSON 值展开为多行。
- `packets --time cuc|cds` 从包二级头开头的 P 字段解析时间，输出载荷时跳过时间码。若二级头还有其他字段，传 `--secondary-header-length N` 指定整个二级头长度并跳过它。无二级头时 `time` 为 `null`。
- `stats` 的 `frames` 和 `rejected` 均计入 CRC 失败的候选帧。`lost_frames` 按主信道计数缺口统计。筛选只影响 `selected_frames`、`packets` 和各信道明细，全流诊断始终保留。
- `sync.skipped_bytes` 只累计首次同步前及两次成功同步之间跳过的字节。到文件末尾仍未重新锁定的尾部噪声不计入该值。
- 正常退出码为 0。拒帧、流异常、时间解码或 I/O 失败时返回 1，参数错误返回 2。诊断写到标准错误。

用 `moon run examples/decode_capture --target native` 查看帧和包的解析过程。用 `moon run examples/generate_sample --target native` 重新生成样例。只有 native 工具和文件示例使用 `moonbitlang/async` 读写数据。`moon run examples/packet_stream --target wasm` 在内存中组帧并拆包，也支持 native、wasm-gc 和 js。另有[浏览器拖放示例](examples/browser/README.md)和[差分向量生成及校验说明](vectors/README.md)。

## 浏览器预览

[启动本地解码器](examples/browser/README.md)，点击「载入样例」并切换到「空间包」。样例中 APID 43 的长包跨过一帧 OID，直到偏移 4480 的帧才接收完整。也可以拖入自己的 `.tm` 或 `.bin` 文件，数据在浏览器内处理。

![浏览器解析样例，共 5 帧、6 个空间包、2 条虚拟信道，CRC 失败数为 0](docs/images/browser-packets.png)

## 测试与实测吞吐

在仓库根目录执行 `moon test --target all --deny-warn`。四个后端在调试和发布模式下各通过 306 项测试。手算边界、固定种子随机输入、独立参考实现和命令行测试分别覆盖位域、切块、跨帧包与坏输入。[测试说明](docs/testing.md)包括向量重建、已知差异和 CI 复跑方法。

在 Windows x64、Intel Core i9-11900K、`moonc v1.0.0-rc3+59b6157b9` 上，用 [deframer_bench](examples/deframer_bench/main.mbt) 测量内存解帧。每轮 11,458,560 字节，含 ASM 和 FECF，64 KiB 分块，预热 1 轮后取 7 轮中位数。**native 122.36 MB/s，wasm 67.37 MB/s**。均为发布模式，1 MB = 1,000,000 字节。计时包括搜索、CRC 和产出帧事件，不计磁盘、拆包或 JSON。

## 限制与相邻项目

- 输入应是已完成信道译码的定长 TM 帧流。库不处理物理层、RS 或卷积译码。按位同步和短序列去随机化由库 API 开启，CLI 使用字节对齐的输入。
- 无遥控传输帧、COP-1、CFDP、AOS、USLP、SDLS 或 ECSS PUS。可提取 VCA_SDU 和 OCF 原始字段，未解释 VCA_SDU 内容或 CLCW 子字段。任务方负责二级头格式、历元和时间尺度。
- 8 位帧计数不足以唯一判断长时间中断和发送端重置。默认把模 256 前进 1–128 步视作前进，缺口计入估计丢帧。可按任务调整 `max_gap`。没有 CRC 时，单个 ASM 命中也可能来自载荷。
- 2026-12-27 在 [Mooncakes](https://mooncakes.io/) 用 `moon search` 检索 `ccsds`、`space packet`、`telecommand`、`tmtc`、`cfdp`、`ecss`，核对模块说明后未发现另一套提供上述 CCSDS 遥测接收链的库。此结论限于当日公开索引。
- [moonsatkit](https://github.com/oilleelssq-wq/MoonSatKit) 和 [moonbit-orbit](https://github.com/jjyiiuy/moonbit-orbit) 可用于轨道与任务计算，[moonsat](https://github.com/yydawx/moonsat) 处理导航电文、星历和定位。地面站可以先用这些工具计算轨道或过境条件，再用本库分析采集到的下行数据。

## 许可证与参考来源

按 [Apache-2.0](LICENSE) 发布。依据 [CCSDS 133.0-B-2](https://ccsds.org/Pubs/133x0b2e2.pdf)、[132.0-B-3](https://ccsds.org/Pubs/132x0b3.pdf) 和 [301.0-B-4](https://ccsds.org/Pubs/301x0b4e1.pdf) 独立实现，同步部分另参考 [131.0-B-5](https://ccsds.org/Pubs/131x0b5.pdf)。未移植其他协议栈的代码，仓库不附标准原文。Python [spacepackets 0.32.0](https://github.com/us-irs/spacepackets-py)（Apache-2.0）仅用于生成向量和差分对照，运行库无需 Python。

## 用法

下面的片段可在函数或测试内使用。按示例里的 `@` 名称导入相应子包。根包另提供 `read_u16_be` 和 `bits16` 两个字节与位域工具。

### 空间包

```moonbit
// 组包：数据长度由组包函数根据二级头和用户数据算出。
let header = @packet.PacketPrimaryHeader::new(
  apid=0x42,
  sequence_count=7,
  secondary_header_flag=true,
)
let wire = @packet.build_packet(
  header~,
  secondary_header=b"\x1E\x00\x00\x30\x39\x80\x00",
  user_data=b"\x10\x20\x30",
)

// 解析：返回零拷贝视图和这个包占用的字节数，不复制数据。
let (packet, consumed) = @packet.parse_packet(wire[:])
assert_eq(consumed, 16)
assert_eq(packet.header.apid, 0x42)

// 二级头的布局由任务自行规定，它的长度要由调用方给出；这里是 7 字节的 CUC 时间码。
let user_data = packet.user_data(secondary_header_len=7).unwrap()
assert_eq(user_data.to_owned(), b"\x10\x20\x30")
```

`parse_packet` 默认只接受包版本号 0，包长不超过 65542 字节，两者都可以用 `PacketOptions` 调整。解析失败时抛出 `PacketError`，用 `catch` 接住：

```moonbit
try @packet.parse_packet(buffer[:]) catch {
  err => println("坏包：\{err}")
} noraise {
  (packet, _) => println("收到 \{packet}")
}
```

空闲包（APID 全 1）由 `is_idle()` 识别；`0x7FE` 是普通 APID，不特殊处理。

调试时可以用 `packet.dump()` 得到多行文本：先是十六进制的字节，再是逐个字段的取值。

### 时间码

导入子包 `Mr-Shi123/moonccsds/timecode`：

```json
import {
  "Mr-Shi123/moonccsds/timecode",
}
```

CCSDS 301.0-B-4 的时间码由可选的 P 域（说明格式）和 T 域（时间值）组成。本库解析 CUC、CDS 和 CCS 三种，`decode` 返回时间码和它占用的字节数。

CUC 是从历元起的基本时间计数，再加一段二进制小数；基本时间 1–7 字节，小数 0–10 字节。P 域说明两者的长度，以及历元是标准的 1958-01-01 还是机构自定义的：

```moonbit
// 二级头里的 7 字节 CUC 时间码。P 域 0x1E 说明：历元是 1958-01-01，
// 基本时间 4 字节，小数 2 字节。
let (stamp, consumed) = @timecode.CucTime::decode(b"\x1E\x00\x00\x30\x39\x80\x00"[:])
assert_eq(consumed, 7)
assert_eq(stamp.basic, 12345UL)
assert_eq(stamp.fractional, b"\x80\x00")
assert_eq(stamp.to_milliseconds_since_epoch(), 12345500L)
println(stamp)
```

```text
CUC 1958-01-01T03:25:45.500 TAI
```

CUC 以 TAI 为基准，本库不内置闰秒表：换算到 Unix 时间和日历日期时，由调用方给出当时的 TAI − UTC 偏移（2017 年以来是 37 秒）：

```moonbit
let (cuc, _) = @timecode.CucTime::decode(b"\x1E\x00\x00\x30\x39\x80\x00"[:])
assert_eq(cuc.to_unix_milliseconds(tai_minus_utc_seconds=37), -378678891500L)
assert_eq(cuc.to_civil_date(tai_minus_utc_seconds=37).to_string(), "1958-01-01")
```

CDS 是从历元起的天数（16 或 24 位）、当日毫秒（32 位），以及可选的子毫秒段（16 位表示 0–999 微秒，32 位表示 0–999,999,999 皮秒）。它以 UTC 为基准，每天按 86400 秒算：

```moonbit
// P 域 0x41 说明：历元是 1958-01-01，日段 16 位，子毫秒段 16 位。
let (cds, _) = @timecode.CdsTime::decode(b"\x41\x11\x1F\x05\x26\x58\x18\x01\xF4"[:])
assert_eq(cds.day, 4383U)
assert_eq(cds.ms_of_day, 86399000U)
assert_eq(cds.submilliseconds, 500U)
assert_eq(cds.to_unix_milliseconds(), 86399000L)
assert_eq(cds.to_unix_nanoseconds(), 86399000500000L)
println(cds)
```

```text
CDS 1970-01-01T23:59:59.000 + 500 us UTC
```

正闰秒那一秒的当日毫秒是 86,400,000–86,400,999，超出附录 A 的默认上限。知道当天有闰秒时放宽上限才会接受它；换算成 Unix 时间后，它落在下一天的第一秒：

```moonbit
// 1970-01-01 23:59:60.000，一个假想的闰秒。
let leap = b"\x40\x11\x1F\x05\x26\x5C\x00"
try @timecode.CdsTime::decode(leap[:]) catch {
  err => println(err)
} noraise {
  _ => println("accepted without the relaxed limit")
}
let (at_leap, _) = @timecode.CdsTime::decode(
  leap[:],
  max_ms_of_day=@timecode.MAX_MS_OF_DAY_LEAP,
)
assert_eq(at_leap.to_unix_milliseconds(), 86400000L)
println(at_leap)
```

```text
time code: 86400000 milliseconds of day, 86399999 at most
CDS 1970-01-01T23:59:60.000 UTC
```

CCS 用 BCD 直接记公历日期和一天中的时间，基准是 UTC：年 2 字节，然后是月、日（或者 16 位的年积日）和时、分、秒各 1 字节，最后是 0 到 6 个子秒段，依次是 10⁻² 秒到 10⁻¹² 秒的十进制数字：

```moonbit
// P 域 0x59 说明：用年积日，带一个子秒段。
// 2026 年的第 354 天 12:34:56.25，即 12 月 20 日。
let (ccs, _) = @timecode.CcsTime::decode(b"\x59\x20\x26\x03\x54\x12\x34\x56\x25"[:])
assert_eq(ccs.date.to_string(), "2026-12-20")
assert_eq(ccs.hour * 3600 + ccs.minute * 60 + ccs.second, 45296)
assert_eq(ccs.to_unix_milliseconds(), 1797770096250L)
println(ccs)
```

```text
CCS 2026-12-20T12:34:56.25 UTC
```

解码时按附录 A 检查每一段：日期必须存在，秒不超过 59。正闰秒的 60 秒要在解码时传 `allow_leap_second=true` 才接受，换算成 Unix 时间时算作下一分钟的第一秒。

发送侧用 `new` 从各字段构造时间码，`encode` 得到字节。省略 P 域时，布局由调用方给出：

```moonbit
let layout = @timecode.CucLayout::new(basic_octets=4, fractional_octets=2)
let encoded = @timecode.CucTime::new(
  layout~,
  basic=12345UL,
  fractional=b"\x80\x00",
).encode()
assert_eq(encoded, b"\x1E\x00\x00\x30\x39\x80\x00")

// 布局已知、不带 P 域的时间码：只剩 T 域的 6 个字节。
let (bare, consumed) = @timecode.CucTime::decode(
  b"\x00\x00\x30\x39\x80\x00"[:],
  layout~,
)
assert_eq(consumed, 6)
assert_eq(bare.basic, 12345UL)
```

解析失败时抛出 `TimecodeError`：字节不够是 `TooShort`，时间码标识不是这三种之一是 `UnknownTimeCode`，子毫秒段或分辨率用了保留值是 `ReservedSubmilliseconds`、`ReservedResolution`，BCD 字节不是两个十进制数字是 `NotDecimal`，日期或时间超出附录 A 的范围是 `FieldOutOfRange`，换算装不下 64 位是 `Overflow`。历元默认是 1958-01-01；P 域只能说明历元是机构自定义的，说不出它的位置，所以这类时间码要再传入 `agency_epoch_unix_millis`（相对 1970-01-01 的毫秒数），否则抛出 `AgencyEpochRequired`。换算全程用整数，小数部分截断，不回绕；解码后再编码得到原来的字节，连 P 域把长度分在两个字节的哪一种写法都保持不变。

### 序列计数、分段重组与按 APID 分发

每个 APID 的包序列计数模 16384 循环。发送侧用 `SequenceCounter` 取计数；接收侧每个 APID 用一个 `SequenceTracker` 判断包流是否正常：

```moonbit
let counter = @packet.SequenceCounter::new()
let outbound = @packet.PacketPrimaryHeader::new(
  apid=0x42,
  sequence_count=counter.next(),
)
assert_eq(outbound.sequence_count, 0)

let tracker = @packet.SequenceTracker::new()
for count in [5, 7, 6, 8] {
  println("\{count}: \{tracker.observe(count)}")
}
```

```text
5: in order
7: gap: expected 6, got 7, 1 lost
6: out of order
8: in order
```

共有六种事件。`InOrder` 和 `Wrapped`（跨过 16383 到 0）表示正常。`Gap` 表示向前跳了最多 `max_gap` 个计数（默认 2048），并给出丢了多少。`Duplicate` 是已经收到过的计数，`OutOfOrder` 是被报过丢失之后才迟到的包。其余情况是 `Resync`，比如发送端重置了计数器，这时跟踪器改为以新计数为基准。已收到的计数连续两个递增着再来，也按重置处理，所以按顺序重发的多个重复包会被报成 `Resync`。迟到的包和重复的包不会改变基准。

分段发送的数据用 `SegmentReassembler` 重组，每个 APID 一个。未分段的包直接输出；首段开始缓冲，之后每个分段的计数必须紧接上一个包，末段到达时输出完整的数据：

```moonbit
let reassembler = @packet.SegmentReassembler::new()
ignore(
  reassembler.observe(
    flags=@packet.SequenceFlags::First,
    sequence_count=10,
    data=b"ab"[:],
  ),
)
for event in reassembler.observe(
  flags=@packet.SequenceFlags::Last,
  sequence_count=11,
  data=b"cd"[:],
) {
  println(event)
}
```

```text
completed: user data of length 4
```

缺了分段、没有首段、新的首段插进来，或者重组的数据超过缓冲上限（默认 1 MiB）时，缓冲会被丢弃并报告原因，缺段的数据不会拼出来。

`PacketRouter` 按 APID 把包交给处理器。二级头的长度在登记时给出，处理器拿到的就是用户数据；没有登记的 APID 交给默认处理器，没有默认处理器就丢弃：

```moonbit
let routed = @packet.build_packet(
  header=@packet.PacketPrimaryHeader::new(
    apid=0x42,
    secondary_header_flag=true,
  ),
  secondary_header=b"\x1E\x00\x00\x30\x39\x80\x00",
  user_data=b"\x10\x20\x30",
)
let (incoming, _) = @packet.parse_packet(routed[:])
let router = @packet.PacketRouter::new()
router.on_apid(
  apid=0x42,
  secondary_header_len=7,
  handler=(parsed, user_data) =>
    println("apid \{parsed.header.apid}: \{user_data.length()} octets"),
)
assert_true(router.route(packet=incoming))
```

```text
apid 66: 3 octets
```

### TM 传输帧

导入子包 `Mr-Shi123/moonccsds/tm`：

```json
import {
  "Mr-Shi123/moonccsds/tm",
}
```

TM 传输帧（132.0-B-3 §4.1）以 6 字节的主头开始：传输帧版本号、航天器标识、虚拟信道标识、OCF 标志、主信道帧计数、虚拟信道帧计数，以及数据域状态——二级头标志、同步标志、包序标志、段长标识和首头指针。主头之后依次是可选的帧二级头、数据域、可选的操作控制域（OCF）；物理信道带帧差错控制域（FECF）时，帧尾还有 2 字节。帧长是物理信道的管理参数，每帧相同，所以解析时要先给出它：

```moonbit
// 一帧 11 字节：主头、3 字节数据域、FECF。
let wire = b"\x12\x32\x10\x20\x18\x00\x01\x02\x03\x21\xA4"
let config = @tm.TmFrameConfig::new(
  channel=@tm.TmPhysicalChannel::new(frame_length=11),
)
let frame = @tm.TmFrame::parse(wire[:], config~)
assert_eq(frame.header.scid, 0x123)
assert_eq(frame.header.vcid, 1)
assert_eq(frame.data_field().to_owned(), b"\x01\x02\x03")
assert_eq(frame.fecf(), Some(0x21A4))
println(frame)
```

```text
tm transfer frame of 11 octets: tfvn=0 scid=291 vcid=1 ocf=false mc_count=16 vc_count=32 secondary_header=false sync=false packet_order=false segment_length_id=3 fhp=0 data field 3 octets
```

`TmFrame` 不复制数据：`data_field()` 等访问器给出的是原缓冲的视图，`to_bytes()` 得到独立的副本。信道没有 FECF 时传 `has_fecf=false`；帧长的默认上限是 2048，`max_frame_length` 可以调整。

解析时校验 FECF：不含 FECF 的帧算出的 CRC 要与它相同，不符则抛出 `CrcMismatch{expected, computed}`。`check_fecf()` 是另一种等价的检查，对含 FECF 的整帧算 CRC，结果为 0 才是对的。

每个虚拟信道的管理参数说明它的帧是否总带二级头和 OCF、二级头多长。不给出时，一切按帧内的标志解析：

```moonbit
// 虚拟信道 1 的每一帧都带 6 字节的二级头和一个 OCF。
let of_vc_1 = @tm.TmFrameConfig::new(
  channel=@tm.TmPhysicalChannel::new(frame_length=21),
).with_vc(
  vcid=1,
  settings=@tm.TmVcSettings::new(
    secondary_header=@tm.FieldPresence::Present,
    secondary_header_length=6,
    ocf=@tm.FieldPresence::Present,
  ),
)
let full = @tm.TmFrame::parse(
  b"\x12\x33\x10\x20\x98\x00\x05\x11\x22\x33\x44\x55\x61\x62\x63\x01\x20\x00\x00\xB7\x7C"[:],
  config=of_vc_1,
)
let secondary = full.secondary_header().unwrap()
assert_eq(secondary.data_field().to_owned(), b"\x11\x22\x33\x44\x55")
assert_eq(full.data_field().to_owned(), b"\x61\x62\x63")
// OCF 的 bit 0 为 0：Type-1 报告，通常是 CLCW。
let report = full.ocf().unwrap()
assert_eq(report.is_type_2_report, false)
assert_eq(report.raw().to_owned(), b"\x01\x20\x00\x00")
```

解析失败时抛出 `TmFrameError`：可用字节少于帧长是 `TooShort`；传输帧版本号不是 `00` 是 `BadVersion`；二级头的版本不是 `00`、长度字段是 0 是 `InvalidSecondaryHeader`；帧与虚拟信道的管理参数不符是 `InconsistentSecondaryHeader` 或 `InconsistentFlags`；二级头和帧尾把数据域挤没了是 `DataFieldTooSmall`。数据域至少 1 字节；二级头的长度字段是总长减 1，合法值 1–63。

在承载包或空闲数据的帧里，包序标志保留为 0，段长标识固定为 `11`。标准的接收流程并不因此丢弃帧，所以默认不检查，由 `header.flag_faults()` 报告出来；`strict=true` 时解析会拒绝这样的帧：

```moonbit
// 段长标识为 01，标准规定是 11。
let strict = @tm.TmFrameConfig::new(
  channel=@tm.TmPhysicalChannel::new(frame_length=9),
  strict=true,
)
try
  @tm.TmFrame::parse(b"\x12\x32\x10\x20\x08\x00\x61\xE4\xA8"[:], config=strict)
catch {
  err => println(err)
} noraise {
  _ => println("accepted")
}
```

```text
tm frame: the segment length identifier is 1, although only 3 is defined for packets and idle data
```

首头指针为 `11111111110` 的帧只装空闲数据（OID 帧），由 `is_oid()` 识别，它的数据域填的是附录 D 的伪随机序列。序列从设备启动时起连续生成，不逐帧重启，所以每条帧流配一个 `OidSequence`：发送侧用 `take` 或 `fill` 取序列，接收侧用 `matches` 比对，比对成功才前进：

```moonbit
let idle = @tm.TmFrame::parse(
  b"\x12\x32\x10\x20\x1F\xFE\xFF\xFF\xFF\xFF\x6D\xB6\xD8\x61\x45\x1F\x11\xF9\xF3"[:],
  config=@tm.TmFrameConfig::new(
    channel=@tm.TmPhysicalChannel::new(frame_length=19),
  ),
)
assert_true(idle.is_oid())
let sequence = @tm.OidSequence::new()
assert_true(sequence.matches(idle.data_field()))
assert_eq(sequence.take(4), b"\xF1\x97\x16\x72")
```

发送侧用 `build_tm_frame` 拼帧：给出主头、数据域和可选的二级头与 OCF，它按管理参数核对这些部分，再补上 FECF。数据域要正好填满帧：

```moonbit
let built = @tm.build_tm_frame(
  header=@tm.TmFrameHeader::new(
    scid=0x123,
    vcid=1,
    master_channel_frame_count=0x10,
    vc_frame_count=0x20,
  ),
  data_field=b"\x01\x02\x03",
  config=@tm.TmFrameConfig::new(
    channel=@tm.TmPhysicalChannel::new(frame_length=11),
  ),
)
assert_eq(built, b"\x12\x32\x10\x20\x18\x00\x01\x02\x03\x21\xA4")
```

调试时 `frame.dump()` 给出多行文本：先是每行 8 字节的十六进制，再是主头各字段，以及各部分在帧里的位置和长度。

### 帧验收、帧计数与接收器

标准的接收端分成几级功能（132.0-B-3 §4.3）：全帧接收校验 CRC，主信道解复用检查传输帧版本号和航天器标识，虚拟信道解复用检查虚拟信道标识，虚拟信道接收再按管理参数拆出各部分。`FrameAcceptor` 按这个顺序看一帧，报告最先发现的问题。管理参数说明这条物理信道上有哪些航天器、每个航天器用哪些虚拟信道（表 5-1、表 5-2）：

```moonbit
let config = @tm.TmFrameConfig::new(
  channel=@tm.TmPhysicalChannel::new(frame_length=11),
)
let acceptor = @tm.FrameAcceptor::new(config~).with_master_channel(
  scid=0x123,
  vcids=[1, 3],
)
// 航天器 0x123 的虚拟信道 1：放行。
let frame = acceptor.accept(b"\x12\x32\x10\x20\x18\x00\x01\x02\x03\x21\xA4"[:])
assert_eq(frame.header.vcid, 1)
// 虚拟信道 2 没有登记：拒绝，并说明原因。
try
  acceptor.accept(b"\x12\x34\x10\x20\x18\x00\x01\x02\x03\xA1\x6F"[:])
catch {
  err => println(err)
} noraise {
  _ => println("handed on")
}
```

```text
tm frame: virtual channel 2 is not one spacecraft 291 uses
```

拒绝的原因都是 `TmFrameError`：`TooShort`、`CrcMismatch`、`BadVersion`、`UnknownScid`、`UnknownVcid`，以及解析一帧时的那几种（二级头不合法、与管理参数不符等）。新建立的验收器不认识任何航天器，所有帧都按 `UnknownScid` 拒绝；再调 `with_master_channel` 登记航天器和它的虚拟信道，`with_vc` 给其中某个虚拟信道单独设置管理参数。

`TmReceiver` 把验收、帧计数和统计串起来。每推入一帧，返回一组事件：被拒绝的帧给出 `FrameRejected` 和原因；放行的帧先报告帧计数里的异常（`FrameCount`），再给出 `FrameAccepted`，然后是它带的各部分，即 `SecondaryHeader`、`Ocf`、`OidFrame` 或 `VcaSdu`；开了拆包时，承载数据包的帧再给出 `Extraction`（见下一节）：

```moonbit
let acceptor = @tm.FrameAcceptor::new(
  config=@tm.TmFrameConfig::new(
    channel=@tm.TmPhysicalChannel::new(frame_length=11),
  ),
).with_master_channel(scid=0x123, vcids=[1, 3])
let receiver = @tm.TmReceiver::new(acceptor~)
let frames = [
  b"\x12\x32\x10\x20\x18\x00\x01\x02\x03\x21\xA4",
  b"\x12\x32\x12\x22\x18\x00\x01\x02\x03\xCA\x07",
  b"\x12\x32\x10\x20\x18\x00\x01\x02\x83\x21\xA4",
]
for wire in frames {
  for event in receiver.push_frame(wire[:]) {
    println(event)
  }
}
println(receiver.stats())
```

```text
accepted: tm transfer frame of 11 octets: tfvn=0 scid=291 vcid=1 ocf=false mc_count=16 vc_count=32 secondary_header=false sync=false packet_order=false segment_length_id=3 fhp=0 data field 3 octets
frame count of master channel of spacecraft 291: gap: expected 17, got 18, 1 lost
frame count of virtual channel 1 of spacecraft 291: gap: expected 33, got 34, 1 lost
accepted: tm transfer frame of 11 octets: tfvn=0 scid=291 vcid=1 ocf=false mc_count=18 vc_count=34 secondary_header=false sync=false packet_order=false segment_length_id=3 fhp=0 data field 3 octets
rejected: tm frame: the frame error control field holds 0x21a4, the CRC of the frame is 0xb02c
3 frames of 33 octets: 2 handed on, 1 refused, 1 of those with a wrong frame error control field
```

第二帧的两个帧计数各跳了一格，所以主信道和虚拟信道 1 各报丢了一帧；第三帧的 FECF 不对，在计数之前就被拒绝。

主信道帧计数和虚拟信道帧计数都模 256 循环，各由一个 `FrameCountTracker` 跟踪。它报告 `InOrder`、`Gap{expected, got, lost}`、`Duplicate`、`OutOfOrder` 或 `Resync`；从 255 到 0 不算异常。计数只有 8 位，分不清"丢了很多帧"和"计数器被重置"：从 202 跳到 0，报告的是丢了 53 帧。空闲帧（OID 帧）同样计数。`TmStats` 记录帧数、字节数、被拒绝的帧数和其中 FECF 不对的帧数，以及每个主信道、每个虚拟信道的帧数和首末帧计数。事件里的字节是推入的缓冲的视图，缓冲不改才能继续使用。

### 帧内拆包与组帧

承载数据包的虚拟信道里，空间包首尾相接，中间没有空隙，所以一个包可以在一帧的任何位置开始、在任何位置结束。首头指针说明数据域里第一个包从哪里开始；没有包在数据域里开始时它是全 1。`PacketExtractor` 是一个虚拟信道的包提取功能（132.0-B-3 §4.3.2）：每来一帧，把它的数据域和首头指针交给它，它交出完整的包。

```moonbit
// 虚拟信道 1 的帧长 21 字节：主头、13 字节的数据域、FECF。
let config = @tm.TmFrameConfig::new(
  channel=@tm.TmPhysicalChannel::new(frame_length=21),
)
let long = @packet.build_packet(
  header=@packet.PacketPrimaryHeader::new(apid=0x42),
  user_data=b"\x00\x01\x02\x03\x04\x05\x06\x07\x08\x09",
)
let short = @packet.build_packet(
  header=@packet.PacketPrimaryHeader::new(apid=0x43, sequence_count=1),
  user_data=b"\x0A\x0B\x0C\x0D",
)
// 16 字节的 long 放不进一帧：前 13 字节在第一帧里，剩下的 3 字节在第二帧
// 开头，后面紧跟着 10 字节的 short，正好填满第二帧。
let first = @tm.build_tm_frame(
  header=@tm.TmFrameHeader::new(
    scid=0x123,
    vcid=1,
    vc_frame_count=0,
    first_header_pointer=0,
  ),
  data_field=long[0:13].to_owned(),
  config~,
)
let second = @tm.build_tm_frame(
  header=@tm.TmFrameHeader::new(
    scid=0x123,
    vcid=1,
    vc_frame_count=1,
    first_header_pointer=3,
  ),
  data_field=long[13:].to_owned() + short,
  config~,
)
let extractor = @tm.PacketExtractor::new()
for wire in [first, second] {
  let frame = @tm.TmFrame::parse(wire[:], config~)
  for
    event in extractor.push_data_field(
      frame.data_field(),
      fhp=frame.header.first_header_pointer,
    ) {
    println(event)
  }
}
println(extractor.stats())
```

```text
packet of 16 octets, apid 66
packet of 10 octets, apid 67
2 packets extracted, 0 idle packets discarded, 0 packets given up; apid 66: 1 packet; apid 67: 1 packet
```

第一帧里 `long` 还不完整，所以没有输出；第二帧把它补齐，两个包一起交出来。跨帧的包是拷贝，交出之后一直有效；完全在一帧之内的包是原缓冲的视图，只在这个缓冲不改时有效。空闲包（APID 全 1）计数后丢弃；只装空闲数据的帧（首头指针为 `11111111110`）直接跳过，正在接收的包等下一帧。

丢帧时接收端从帧计数上察觉，调用 `on_frame_loss()`，收到一半的包就此放弃，不再等它的后半段。`finish` 在流结束时做同样的事，`reset` 清空一切。默认只报告放弃了这个包；`deliver_incomplete=true` 时，把已收到的部分一并交出（表 5-4 里"是否要求交付不完整的包"这项管理参数）：

```moonbit
let extractor = @tm.PacketExtractor::new(deliver_incomplete=true)
// 一个 16 字节的包先到了 13 字节，然后丢了一帧。
ignore(
  extractor.push_data_field(
    b"\x00\x42\xC0\x00\x00\x09\x00\x01\x02\x03\x04\x05\x06"[:],
    fhp=0,
  ),
)
for event in extractor.on_frame_loss() {
  println(event)
}
// 下一帧整个是续包的数据，却没有包正在接收：丢弃，并报告。
for
  event in extractor.push_data_field(
    b"\x07\x08\x09\x0A\x0B\x0C\x0D\x00\x01\x02\x03\x04\x05"[:],
    fhp=0x7FF,
  ) {
  println(event)
}
println(extractor.stats())
```

```text
packet given up after 13 of 16 octets
incomplete packet of 13 octets
continuation of a packet that is not being received: 13 octets discarded
0 packets extracted, 0 idle packets discarded, 1 packet given up
```

其余的事件说明数据域里的八位组是怎么处理的。`SkippedLeadingBytes`：第一个包之前有一些不属于任何正在接收的包的八位组，跳过。`InconsistentFirstHeaderPointer`：首头指针与正在接收的包长对不上，这个包被放弃，以首头指针为准接着取包（§4.3.2.4）。`InvalidFirstHeaderPointer`：首头指针超出数据域，或在数据域末尾却没有包恰好在这里结束，整个数据域丢弃。`PacketTooLong`：包头给的包长超过上限，这个包和其后的数据域一起丢弃。`UnsupportedPacketVersion`：包版本号不在有效之列，按包长跳过。`IdlePackets`：帧内取出的空闲包，说明个数。为正在接收的包保留的八位组不会超过最大包长。

`new` 的 `options` 与 `parse_packet` 的相同：有效的包版本号和最大包长，默认是版本 0 和 65542 字节。`stats` 给出已取出的包数、丢弃的空闲包数、放弃的包数，以及按 APID 升序的包数。

`TmReceiver` 接上拆包只要加 `with_extraction()`，每个虚拟信道各有一个拆包器；`with_vc_extraction` 只开某一条虚拟信道。帧计数替调用方判断丢帧：虚拟信道帧计数报告 `Gap`、`Resync` 或 `OutOfOrder` 时，先把正在接收的包放弃；计数为 `Duplicate` 或 `OutOfOrder` 的帧来得太迟或已经收过，它的数据域不再拆。承载数据包的帧，每取出一个包、每出一件别的事，都给出一个 `Extraction` 事件：

```moonbit
let receiver = @tm.TmReceiver::new(
  acceptor=@tm.FrameAcceptor::new(
    config=@tm.TmFrameConfig::new(
      channel=@tm.TmPhysicalChannel::new(frame_length=21),
    ),
  ).with_master_channel(scid=0x123, vcids=[1]),
).with_extraction()
// 第 0 帧到了，第 1 帧丢了，第 2、3 帧到了。第 0 帧里是一个 16 字节包的
// 前 13 字节；第 2 帧先是一段没有在接收的包尾，然后是一个 8 字节的包；
// 第 3 帧是一个 13 字节的包。
let frames = [
  b"\x12\x32\x00\x00\x18\x00\x00\x42\xC0\x00\x00\x09\x00\x01\x02\x03\x04\x05\x06\x27\x5F",
  b"\x12\x32\x02\x02\x18\x05\xEE\xEE\xEE\xEE\xEE\x00\x43\xC0\x01\x00\x01\x0A\x0B\xF7\xCF",
  b"\x12\x32\x03\x03\x18\x00\x00\x44\xC0\x02\x00\x06\x10\x11\x12\x13\x14\x15\x16\x92\x61",
]
for wire in frames {
  for event in receiver.push_frame(wire[:]) {
    match event {
      FrameAccepted(..) => ()
      other => println(other)
    }
  }
}
println(
  receiver.stats().master_channels[0].virtual_channels[0].extraction.unwrap(),
)
```

```text
frame count of master channel of spacecraft 291: gap: expected 1, got 2, 1 lost
frame count of virtual channel 1 of spacecraft 291: gap: expected 1, got 2, 1 lost
extraction from virtual channel 1 of spacecraft 291: packet given up after 13 of 16 octets
extraction from virtual channel 1 of spacecraft 291: 5 octets skipped before the first packet that starts here
extraction from virtual channel 1 of spacecraft 291: packet of 8 octets, apid 67
extraction from virtual channel 1 of spacecraft 291: packet of 13 octets, apid 68
2 packets extracted, 0 idle packets discarded, 1 packet given up; apid 67: 1 packet; apid 68: 1 packet
```

`Extraction` 里的包可以直接交给上一节的 `PacketRouter`、`SequenceTracker` 或 `SegmentReassembler`。`receiver.extractor(scid, vcid)` 取出某条虚拟信道的拆包器，`receiver.finish()` 结束所有虚拟信道的流，`receiver.reset()` 也清空拆包器；统计里每个虚拟信道的 `extraction` 是它的拆包统计，没开拆包时是 `None`。

发送这一侧由 `TmFramer` 模拟：包依次交给 `push_packet`，首尾相接，数据域满了就产出一帧，首头指针由帧内各包的起点得到。`finish` 结束一条流，用空闲包把最后一帧填满；填不满一个空闲包时，把这一帧里起头的整包挪到下一帧去，流就尽量结束在包的边界上。它主要用在测试里和模拟发送端：

```moonbit
let config = @tm.TmFrameConfig::new(
  channel=@tm.TmPhysicalChannel::new(frame_length=21),
)
let framer = @tm.TmFramer::new(config~, scid=0x123, vcid=1)
let frames : Array[Bytes] = []
// 16、10、7、7 字节的四个包，一共 40 字节。
for (apid, count, data) in [
  (0x42, 0, b"\x00\x01\x02\x03\x04\x05\x06\x07\x08\x09"),
  (0x43, 1, b"\x0A\x0B\x0C\x0D"),
  (0x44, 2, b"\x20"),
  (0x45, 3, b"\x30"),
] {
  let packet = @packet.build_packet(
    header=@packet.PacketPrimaryHeader::new(apid~, sequence_count=count),
    user_data=data,
  )
  frames.append(framer.push_packet(packet[:]))
}
// 流结束：最后一个包还差 1 字节，它之后用空闲包把这一帧填满。
frames.append(framer.finish())
for wire in frames {
  let frame = @tm.TmFrame::parse(wire[:], config~)
  println(
    "frame \{frame.header.vc_frame_count}: first header pointer \{frame.header.first_header_pointer}",
  )
}
// 发出去的帧交给开了拆包的接收器。
let receiver = @tm.TmReceiver::new(
  acceptor=@tm.FrameAcceptor::new(config~).with_master_channel(
    scid=0x123,
    vcids=[1],
  ),
).with_extraction()
for wire in frames {
  for event in receiver.push_frame(wire[:]) {
    match event {
      Extraction(scid=_, vcid=_, event~) => println(event)
      _ => ()
    }
  }
}
```

```text
frame 0: first header pointer 0
frame 1: first header pointer 3
frame 2: first header pointer 0
frame 3: first header pointer 1
packet of 16 octets, apid 66
packet of 10 octets, apid 67
packet of 7 octets, apid 68
packet of 7 octets, apid 69
1 idle packet discarded
```

`TmFramer::new` 按 `config` 核对一切：`secondary_header` 和 `ocf` 不为空时每一帧都带上，虚拟信道的管理参数要求带的必须传；`fill` 是填满末帧的空闲包里的数据；`frame_count` 和 `master_count` 是第一帧的两个帧计数，此后每帧加一，模 256 循环。一个主信道的帧出自几个组帧器时，每次调用用 `master_count` 给出主信道帧计数。`push_packet` 只接受 `parse_packet` 接受的包，否则抛出 `PacketError`；`idle_frame()` 随时产出一帧只装空闲数据的帧，不影响正在组的那一帧。

### 字节流同步、解帧与接收流水线

在 `moon.pkg` 中导入需要的包。单独解帧只需第一项。

```
import {
  "Mr-Shi123/moonccsds/deframer",
  "Mr-Shi123/moonccsds/tm",
  "Mr-Shi123/moonccsds/packet",
}
```

`Deframer` 默认搜索四字节同步标记 `1A CF FC 1D`，并校验每帧的 FECF。`frame_length` 包含 FECF，不含 ASM。下面的例子从两个噪声字节开始，第一次输入恰好把 ASM 切成两半。

```moonbit
let config = @deframer.DeframerConfig::new(frame_length=12)
let stream = @deframer.Deframer::new(config)
let frame = b"\x12\x32\xfe\x01\x1f\xfe\xff\xff\xff\xff\x44\x0b"
let capture = b"xx" + @deframer.sync_marker + frame
assert_eq(stream.push(capture[:4]), [])
assert_eq(stream.push(capture[4:]), [
  SyncAcquired,
  Frame(offset=6L, bytes=frame),
])
assert_eq(stream.finish(), [])
```

`push` 接受任意大小的分块。`Frame` 和 `BadCrc` 的 `offset` 是帧首在原始输入中的字节位置，从零开始。首次锁定时先收到 `SyncAcquired`，再收到用于确认的所有帧。锁定后每帧立即交付。CRC 错误会产生 `BadCrc`，预期位置缺少 ASM 或 CRC 错误会使已锁定的流产生一次 `SyncLost`。搜索时会重新检查失败候选内部可能的 ASM。

恢复时的 `Resumed` 给出跳过的完整字节数，以及按主信道帧计数估算的丢帧数。只有同一主信道的计数按模 256 前进 1–128 步时才给出估算，其余为 `None`。长时间中断和计数器重置可能无法区分。流末调用 `finish()`，未收齐的帧或未确认的整组会产生 `Truncated`，位置和长度从该组的第一个 ASM 算起。

| 设置 | 用法 |
| --- | --- |
| `has_fecf=false` | 帧尾没有校验字段。建议用 `confirm_frames=2` 或更大值降低误锁概率。 |
| `confirm_frames` | 首次锁定和恢复都需要的连续完整帧数，默认 1。 |
| `max_buffer` | 默认 1 MiB。至少容纳一组确认帧及其标记，按位模式再加 1 字节。字节对齐搜索时，未找到标记只保留最多 3 字节的候选前缀。 |
| `mode=Raw` | 从偏移 0 起按帧长切分，无 ASM。坏帧按整帧跳过，无法校正插入或丢失的字节。 |
| `mode=BitAsm` | 从最高位开始逐位搜索。锁定或恢复之后的 `BitAlignment` 给出帧首所在字节内的位号 0–7。 |
| `derandomize=true` | 传给 `Deframer::new` 或 `TmPipeline::new`。每帧从头应用 [131.0-B-5 §10.4.2](https://ccsds.org/Pubs/131x0b5.pdf#page=71) 的兼容短序列，再验 CRC。序列周期为 255 位，字节掩码每 255 字节重复。默认关闭。 |

要直接取包，用 `TmPipeline` 接入配置好信道的 `TmReceiver`。示例中的 14 字节空间包恰好填满一帧的数据域。

```moonbit
let channel = @tm.TmPhysicalChannel::new(frame_length=22)
let config = @tm.TmFrameConfig::new(channel~)
let acceptor = @tm.FrameAcceptor::new(config~).with_master_channel(
  scid=9, vcids=[0],
)
let pipe = @deframer.TmPipeline::new(
  config=@deframer.DeframerConfig::new(frame_length=22),
  receiver=@tm.TmReceiver::new(acceptor~).with_extraction(),
)
let sender = @tm.TmFramer::new(config~, scid=9, vcid=0)
let packet = @packet.build_packet(
  header=@packet.PacketPrimaryHeader::new(apid=42),
  user_data=b"12345678",
)
let wire = @deframer.sync_marker + sender.push_packet(packet[:])[0]
for event in pipe.push(wire[:]) + pipe.finish() {
  match event {
    Reception(offset=Some(pos), event=Extraction(event=Packet(packet=p), ..)) =>
      println("frame at \{pos}, APID \{p.header.apid}, \{p.to_bytes().length()} octets")
    _ => ()
  }
}
```

```text
frame at 4, APID 42, 14 octets
```

同步和 CRC 事件通过 `Deframing` 返回，验收、帧计数和拆包事件通过 `Reception` 返回。包事件的位置指向完成该包的帧。流末清理残包产生的事件位置为 `None`。`pipe.receiver.stats()` 只统计送达接收器的帧，解帧阶段拦下的坏 CRC 需从 `BadCrc` 单独统计。处理下一份独立采集前调用 `pipe.reset()`。


### CRC-16/CCSDS

```json
import {
  "Mr-Shi123/moonccsds/crc",
}
```

```moonbit
// 一次性计算。0x29B1 是 ASCII 字符串 "123456789" 的检验值。
let checksum = @crc.crc16_ccsds(b"123456789"[:])
assert_eq(checksum, 0x29B1)

// 增量计算：输入可以分任意多次喂入，结果相同。
let hasher = @crc.Crc16Ccsds::new()
hasher.update(b"1234"[:])
hasher.update(b"56789"[:])
assert_eq(hasher.finalize(), 0x29B1)

// 给帧追加帧差错控制域（FECF），再校验。
let frame = @crc.append_fecf(b"\x12\x32\x10\x20\x18\x00\xA5")
assert_true(@crc.check_fecf(frame[:]))
```

## 可运行示例

```sh
moon run examples/packet_roundtrip
```

```text
built  16 octets
       0842c00700091e000030398000102030
parsed 16 octets
       space packet of 16 octets: pvn=0 type=telemetry secondary_header=true apid=66 flags=unsegmented sequence_count=7 data_length=9 total=16 idle=false
data field      1e000030398000102030
user data field 102030
time stamp      CUC 1958-01-01T03:25:45.500 TAI
```

---

[回到快速上手](#安装与快速上手) · [测试与开发](docs/testing.md) · [版本记录](CHANGELOG.md)

# moonccsds

**简体中文** · [English](https://github.com/Mr-Shi123/moonccsds/blob/main/README.en.md)

CCSDS 空间包、TM 遥测传输帧和星载时间码的纯 MoonBit 实现：从原始字节流中同步并解出遥测帧、提取空间包。核心代码只做纯计算，不含文件和网络 I/O，不依赖第三方库，native、wasm、wasm-gc、js 四个后端都能构建和测试。

> **状态：开发中。** CRC-16/CCSDS、空间包、包的序列计数跟踪、分段重组和分发，以及 CUC、CDS 和 CCS 时间码已经完成，并与参考实现或独立计算做了差分对照；标为"计划中"的部分还不能用。已实现的功能都在仓库的 `main` 分支上；mooncakes 上的 0.1.0 只含 CRC-16 和空间包，其余要等下一次发布。

## 功能状态

| 部分 | 规范依据 | 状态 |
| --- | --- | --- |
| CRC-16/CCSDS（帧差错控制域 FECF） | CCSDS 132.0-B-3 §4.1.6 | 已实现 |
| 空间包：主头、整包解析与构造 | CCSDS 133.0-B-2 §4.1 | 已实现 |
| 包序列计数跟踪、分段重组、按 APID 分发 | CCSDS 133.0-B-2 §4.3 | 已实现 |
| CUC、CDS、CCS 时间码：解析、构造、换算 | CCSDS 301.0-B-4 §3.1–§3.4、附录 A | 已实现 |
| TM 传输帧：解析、验收、拆包 | CCSDS 132.0-B-3 | 计划中 |
| 字节流帧同步与解帧（ASM `1ACFFC1D`） | CCSDS 132.0-B-3、131.0-B | 计划中 |
| 命令行工具 | — | 计划中 |

## 安装

模块发布在 [mooncakes](https://mooncakes.io/)：

```sh
moon add Mr-Shi123/moonccsds
```

然后在需要它的包的 `moon.pkg` 里导入子包：

```json
import {
  "Mr-Shi123/moonccsds/packet",
}
```

根包 `Mr-Shi123/moonccsds` 另有两个小工具：`read_u16_be` 读取大端 16 位字，`bits16` 按 CCSDS 的位编号（bit 0 是最高位）从 16 位字中取位域。

## 用法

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

导入子包 `Mr-Shi123/moonccsds/timecode`（要等下一次发布才会出现在 mooncakes 上）：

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

CDS 是从历元起的天数（16 或 24 位）、当日毫秒（32 位），以及可选的子毫秒段（16 或 32 位，表示一毫秒的二进制小数）。它以 UTC 为基准，每天按 86400 秒算：

```moonbit
// P 域 0x41 说明：历元是 1958-01-01，日段 16 位，子毫秒段 16 位。
let (cds, _) = @timecode.CdsTime::decode(b"\x41\x11\x1F\x05\x26\x58\x18\x80\x00"[:])
assert_eq(cds.day, 4383U)
assert_eq(cds.ms_of_day, 86399000U)
assert_eq(cds.submilliseconds, 0x8000U)
assert_eq(cds.to_unix_milliseconds(), 86399000L)
assert_eq(cds.to_unix_nanoseconds(), 86399000500000L)
println(cds)
```

```text
CDS 1970-01-01T23:59:59.000 + 0x8000/0x10000 ms UTC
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

## 测试

```sh
moon test --target all
```

126 个测试在四个后端上都通过。与 Python 参考实现 [spacepackets](https://pypi.org/project/spacepackets/) 0.32.0 做了差分对照：1,000 组空间包头的解码和编码、200 个完整包的解析和重建都逐字节一致，序列计数器的 100 段输出（3,911 个取值）也一致；1,000 个 CDS 时间码（7 字节形式）的解析和换算一致，反过来由本库构造的 1,000 个 CDS 时间码，参考实现也都解出相同的日和当日毫秒。参考实现把 1970 年之前的当日时间从当天零点里减掉，所以差分向量只取 1970 年之后的日期，更早的时间用手算向量测试。参考实现不支持 CUC 和 CCS：500 个 CUC 时间码（覆盖全部 77 种布局）的换算结果用 Python 整数运算独立计算，500 个 CCS 时间码（两种历法变体、7 种分辨率，年份从 1 到 9999）用 Python 标准库的日历 `datetime` 独立换算，都做了对照。另有性质测试：随机载荷随机切成 1 到 12 段，逐段组成真实的包再解析、重组，1,000 轮全部与原数据一致；随机字节串解析时要么报错、要么能原样再编码，CUC、CDS 和 CCS 各 20,000 轮。向量由 `tools/` 下的脚本生成，随机种子固定，所以每次生成结果相同。

## 开发

需要 MoonBit 工具链 `moonc v1.0.0-rc1+3c0520448`。CI 使用同一版本号。

```sh
moon check --target all --deny-warn
moon test --target all --deny-warn
```

## 许可证与规范依据

Apache-2.0。依据 CCSDS 蓝皮书 133.0-B-2《Space Packet Protocol》、132.0-B-3《TM Space Data Link Protocol》和 301.0-B-4《Time Code Formats》独立实现；仓库不包含标准文本。蓝皮书可在 [CCSDS 官网](https://public.ccsds.org/publications/)免费下载。

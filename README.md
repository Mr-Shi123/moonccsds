# moonccsds

**简体中文** · [English](https://github.com/Mr-Shi123/moonccsds/blob/main/README.en.md)

CCSDS 空间包、TM 遥测传输帧和星载时间码的纯 MoonBit 实现：从原始字节流中同步并解出遥测帧、提取空间包。核心代码只做纯计算，不含文件和网络 I/O，不依赖第三方库，native、wasm、wasm-gc、js 四个后端都能构建和测试。

> **状态：开发中。** CRC-16/CCSDS、空间包，以及包的序列计数跟踪、分段重组和分发已经完成，并通过了与参考实现的差分测试；标为"计划中"的部分还不能用。已实现的功能都在仓库的 `main` 分支上；mooncakes 上的 0.1.0 只含 CRC-16 和空间包，其余要等下一次发布。

## 功能状态

| 部分 | 规范依据 | 状态 |
| --- | --- | --- |
| CRC-16/CCSDS（帧差错控制域 FECF） | CCSDS 132.0-B-3 §4.1.6 | 已实现 |
| 空间包：主头、整包解析与构造 | CCSDS 133.0-B-2 §4.1 | 已实现 |
| 包序列计数跟踪、分段重组、按 APID 分发 | CCSDS 133.0-B-2 §4.3 | 已实现 |
| CUC 与 CDS 时间码 | CCSDS 301.0-B-4 | 计划中 |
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
```

## 测试

```sh
moon test --target all
```

67 个测试在四个后端上都通过。与 Python 参考实现 [spacepackets](https://pypi.org/project/spacepackets/) 0.32.0 做了差分对照：1,000 组空间包头的解码和编码、200 个完整包的解析和重建都逐字节一致，序列计数器的 100 段输出（3,911 个取值）也一致。另有性质测试：随机载荷随机切成 1 到 12 段，逐段组成真实的包再解析、重组，1,000 轮全部与原数据一致。向量由 `tools/` 下的脚本生成，随机种子固定，所以每次生成结果相同。

## 开发

需要 MoonBit 工具链 `moonc v1.0.0-rc1+3c0520448`。CI 使用同一版本号。

```sh
moon check --target all --deny-warn
moon test --target all --deny-warn
```

## 许可证与规范依据

Apache-2.0。依据 CCSDS 蓝皮书 133.0-B-2《Space Packet Protocol》、132.0-B-3《TM Space Data Link Protocol》和 301.0-B-4《Time Code Formats》独立实现；仓库不包含标准文本。蓝皮书可在 [CCSDS 官网](https://public.ccsds.org/publications/)免费下载。

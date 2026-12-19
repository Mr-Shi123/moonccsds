# moonccsds

**简体中文** · [English](https://github.com/Mr-Shi123/moonccsds/blob/main/README.en.md)

CCSDS 空间包、TM 遥测传输帧和星载时间码的纯 MoonBit 实现：从原始字节流中同步并解出遥测帧、提取空间包。核心代码只做纯计算，不含文件和网络 I/O，不依赖第三方库，native、wasm、wasm-gc、js 四个后端都能构建和测试。

> **状态：开发中。** CRC-16/CCSDS 和空间包已经完成，并通过了与参考实现的差分测试；标为"开发中"和"计划中"的部分还不能用。

## 功能状态

| 部分 | 规范依据 | 状态 |
| --- | --- | --- |
| CRC-16/CCSDS（帧差错控制域 FECF） | CCSDS 132.0-B-3 §4.1.6 | 已实现 |
| 空间包：主头、整包解析与构造 | CCSDS 133.0-B-2 §4.1 | 已实现 |
| 包序列计数跟踪、分段重组辅助 | CCSDS 133.0-B-2 §4.3 | 开发中 |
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

39 个测试在四个后端上都通过。空间包的编解码与 Python 参考实现 [spacepackets](https://pypi.org/project/spacepackets/) 0.32.0 做了差分对照：1,000 组包头的解码和编码、200 个完整包的解析和重建都逐字节一致。向量由 `tools/gen_spacepacket_vectors.py` 生成，随机种子固定，所以每次生成结果相同。

## 开发

需要 MoonBit 工具链 `moonc v1.0.0-rc1+3c0520448`。CI 使用同一版本号。

```sh
moon check --target all --deny-warn
moon test --target all --deny-warn
```

## 许可证与规范依据

Apache-2.0。依据 CCSDS 蓝皮书 133.0-B-2《Space Packet Protocol》、132.0-B-3《TM Space Data Link Protocol》和 301.0-B-4《Time Code Formats》独立实现；仓库不包含标准文本。蓝皮书可在 [CCSDS 官网](https://public.ccsds.org/publications/)免费下载。

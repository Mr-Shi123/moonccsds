# moonccsds

CCSDS 空间包、TM 遥测传输帧和星载时间码的纯 MoonBit 实现：从原始字节流中同步并解出遥测帧、提取空间包。核心代码只做纯计算，不含文件和网络 I/O，不依赖第三方库，native、wasm、wasm-gc、js 四个后端都能构建和测试。

> **状态：开发中。** 下表中标为"计划中"的部分还不能用。

## 功能状态

| 部分 | 规范依据 | 状态 |
| --- | --- | --- |
| CRC-16/CCSDS（帧差错控制域 FECF） | CCSDS 132.0-B-3 §4.1.6 | 开发中 |
| 空间包：主头、整包解析与构造 | CCSDS 133.0-B-2 | 计划中 |
| CUC 与 CDS 时间码 | CCSDS 301.0-B-4 | 计划中 |
| TM 传输帧：解析、验收、拆包 | CCSDS 132.0-B-3 | 计划中 |
| 字节流帧同步与解帧（ASM `1ACFFC1D`） | CCSDS 132.0-B-3、131.0-B | 计划中 |
| 命令行工具与可运行示例 | — | 计划中 |

## 安装

尚未发布到 [mooncakes](https://mooncakes.io/)。

## 开发

需要 MoonBit 工具链 `moonc v1.0.0-rc1+3c0520448`。CI 使用同一版本号。

```sh
moon check --target all --deny-warn
moon test --target all --deny-warn
```

## 许可证与规范依据

Apache-2.0。依据 CCSDS 蓝皮书 133.0-B-2《Space Packet Protocol》、132.0-B-3《TM Space Data Link Protocol》和 301.0-B-4《Time Code Formats》独立实现；仓库不包含标准文本。蓝皮书可在 [CCSDS 官网](https://public.ccsds.org/publications/)免费下载。

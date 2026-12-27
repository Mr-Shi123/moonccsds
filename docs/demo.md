# 三个可复现的遥测演示

在 [moonccsds 仓库](https://github.com/Mr-Shi123/moonccsds) 根目录执行 `moon update`。命令行演示需要 native 工具链。采集文件由 [TmFramer 样例生成器](../examples/sample/sample.mbt) 构造，数据和时间均为合成值。

## 1. 地面站离线解包

分析人员拿到[采集文件](../examples/data/sample.tm)和帧长 1,115 字节。每个帧前有四字节 ASM，帧尾有 FECF。任务约定包二级头为七字节 CUC。

```sh
moon run cmd/moonccsds --target native -- stats examples/data/sample.tm --frame-length 1115 --pretty
moon run cmd/moonccsds --target native -- packets examples/data/sample.tm --frame-length 1115 --vcid 0 --apid 42 --time cuc --secondary-header-length 7 --payload hex
```

先核对总数。5 帧通过验收、0 帧 CRC 失败、2 条虚拟信道各交付 3 个包。第二条命令返回两行，序列号为 0 和 1。时间分别为 2026-01-01 00:00:37.000 和 00:00:37.625 TAI。载荷 `54454d503d323143` 和 `54454d503d323243` 对应 `TEMP=21C` 与 `TEMP=22C`。

## 2. 仿真器跨帧回路

仿真开发者把两个 APID 42 的空间包装入 22 字节 TM 帧，每帧数据域 14 字节。第二个包的主头跨帧。接收侧每次输入七字节，因此 ASM 和帧也可能跨块。

```sh
moon run examples/packet_stream --target wasm
moon run examples/packet_stream --target native
```

两次均应得到下面三行。可将后端替换为 `js` 或 `wasm-gc`。

```text
3 frames, 78 octets with markers
APID 42 sequence 0  Hello
APID 42 sequence 1  MoonBit CCSDS!
```

代码见 [packet_stream](../examples/packet_stream/main.mbt)。若要观察两个虚拟信道交错和长包重组，运行 `moon run examples/decode_capture --target native`。

## 3. 集成测试中排查帧长配置

测试人员用浏览器检查帧表和包表。保持终端运行，演示结束后以 Ctrl+C 停止服务。

```sh
moon build --target js
python -m http.server 8000 --bind 127.0.0.1
```

1. 打开[本地页面](http://127.0.0.1:8000/examples/browser/)，点击「载入样例」。在帧表确认第三帧为 OID。
2. 切换到包表。APID 43 的 1,513 字节包在文件偏移 4480 对应的帧完成，期间穿插了 OID 和另一虚拟信道的帧。
3. 将帧长改成 1114，观察 CRC 异常。恢复到 1115 后，帧数应回到 5，包数回到 6，CRC 失败为 0。这个操作演示配置错误可能造成的现象，不能据此判定真实设备故障。

也可以拖入同样布局的本地 `.bin` 或 `.tm`。文件在浏览器内处理。每张表最多保留前 500 行，汇总按整个文件统计。

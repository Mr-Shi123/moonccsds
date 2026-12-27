# TM 遥测解码器

在仓库根目录运行以下命令。页面通过本机 HTTP 服务读取 MoonBit 构建产物和样例，选择的文件始终留在浏览器内。

```sh
moon build --target js
python -m http.server 8000 --bind 127.0.0.1
```

打开 [本地解码器](http://127.0.0.1:8000/examples/browser/)，点击「载入样例」。这会加载 [sample.tm](../data/sample.tm)，将帧长设为 1115 字节，启用 ASM 和 FECF。预期收到 5 帧（含 1 帧 OID），在 2 条虚拟信道上提取 6 个空间包，CRC 失败数为 0。

![传输帧表，偏移 2242 的第三帧只含空闲数据](../../docs/images/browser-frames.png)

点击「空间包」查看每个包的 APID、序列计数、长度和数据域预览。APID 43 的包长 1,513 字节，包尾位于偏移 4480 的帧中。

![空间包表中 APID 43 的长包已完整接收](../../docs/images/browser-packets.png)

也可以拖入自己的 `.tm` 或 `.bin` 文件，或通过「选择文件」打开。修改参数后页面会自动重新解码。

- 帧长不包含 4 字节的 ASM，含 FECF 时需计入末尾 2 字节。无 ASM 时，文件从第一帧的首字节开始，按固定长度切分。
- 默认接收所有航天器和虚拟信道。帧偏移从 0 开始。跨帧空间包显示收到包尾的那一帧的偏移。包数据域预览含二级头（若有）。
- 汇总统计覆盖整个文件。每个表格保留前 500 行，异常详情显示前 6 条原始诊断。小屏幕可横向滚动表格，也可用 Tab 聚焦表格后按方向键滚动。

[browser.mbt](browser.mbt) 导出 `begin`、`push`、`finish`，底层使用 `TmPipeline`。浏览器的 Web Worker 每次读取 64 KiB。构建使用默认的 `_build/js/debug/build/examples/browser/browser.js`，无需提交生成的 JS 文件。

构建后亦可在仓库根目录用 Node.js 验证解码结果（已在 24.19.0 上测试）。该检查直接调用编译出的 ES 模块，无需启动 HTTP 服务。

```sh
node examples/browser/check.mjs
```

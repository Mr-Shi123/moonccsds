// Copyright 2026 Mr-Shi123
// SPDX-License-Identifier: Apache-2.0
import { begin, push, finish } from "../../_build/js/debug/build/examples/browser/browser.js";

self.onmessage = async ({ data: { file, length, asm, fecf } }) => {
  try {
    if (!file) {
      const response = await fetch("../data/sample.tm");
      if (!response.ok) throw new Error("找不到 examples/data/sample.tm。");
      file = await response.blob();
    }
    if (!file.size) throw new Error("文件为空，请选择包含遥测帧的文件。");
    const capture = begin(length, asm, fecf);
    if (!capture) throw new Error("帧长与校验字段设置不匹配。");
    const size = 64 * 1024;
    for (let i = 0; i < file.size; i += size) {
      const data = await file.slice(i, i + size).arrayBuffer();
      push(capture, new Uint8Array(data));
      if (i % (size * 16) === 0) {
        self.postMessage({ progress: Math.floor(100 * i / file.size) });
      }
    }
    self.postMessage({ report: JSON.parse(finish(capture)) });
  } catch (error) {
    self.postMessage({ error: "无法解码。" + error.message });
  }
};

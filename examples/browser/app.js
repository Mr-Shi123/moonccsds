// Copyright 2026 Mr-Shi123
// SPDX-License-Identifier: Apache-2.0
const byId = id => document.getElementById(id);
const frameColumns = {
  offset: "偏移（字节）", scid: "SCID", vcid: "VCID", mc: "主信道计数",
  vc: "虚拟信道计数", fhp: "FHP", length: "数据域（字节）", kind: "类型"
};
const packetColumns = {
  offset: "完成帧偏移", scid: "SCID", vcid: "VCID", apid: "APID", sequence: "序列计数",
  length: "包长（字节）", preview: "数据域前 12 字节（十六进制）"
};
const picker = byId("file");
const lengthInput = byId("length");
const asm = byId("asm");
const fecf = byId("fecf");
const table = document.querySelector("table");
const instructions = "请在仓库根目录执行 moon build --target js，再通过本地 HTTP 服务打开本页。";
const sample = { name: "sample.tm" };
let selected, worker, report, timer;
let packets = false;

function showRows() {
  byId("frameView").setAttribute("aria-pressed", !packets);
  byId("packetView").setAttribute("aria-pressed", packets);
  const columns = packets ? packetColumns : frameColumns;
  const rows = packets ? report?.packets : report?.frames;
  const total = packets ? report?.packet_count : report?.frame_count;
  byId("grid").hidden = !rows?.length;
  byId("note").hidden = !rows?.length;
  byId("empty").hidden = !!rows?.length;
  table.tHead.replaceChildren();
  table.tBodies[0].replaceChildren();
  if (!report) return;
  if (!rows.length) {
    byId("message").textContent = report.frame_count
      ? "已收到传输帧，未提取到完整的非空闲空间包。"
      : "未收到有效帧。请检查文件、帧长、ASM 和 FECF 设置。";
    return;
  }
  table.setAttribute("aria-label", packets ? "空间包" : "传输帧");
  const header = table.tHead.insertRow();
  for (const title of Object.values(columns)) {
    const th = document.createElement("th");
    th.scope = "col";
    th.textContent = title;
    header.append(th);
  }
  for (const item of rows) {
    const row = table.tBodies[0].insertRow();
    for (const key of Object.keys(columns)) {
      row.insertCell().textContent = key === "preview" ? item[key].toUpperCase() : item[key];
    }
  }
  byId("grid").scrollTo(0, 0);
  const limit = total > rows.length ? "共 " + total + " 条，显示前 " + rows.length + " 条。" : "";
  byId("note").textContent = limit + (packets
    ? "完成帧偏移指收到该包最后一字节的帧在文件中的起始位置。"
    : "偏移从 0 开始，指向帧主头的首字节。OID 表示仅含空闲数据的帧。");
}

function render(result, status, message, error = "") {
  report = result;
  byId("status").textContent = status;
  byId("message").textContent = message;
  byId("error").textContent = error;
  byId("error").hidden = !error;
  byId("frames").textContent = result?.frame_count ?? "—";
  byId("packets").textContent = result?.packet_count ?? "—";
  byId("channels").textContent = result?.channels ?? "—";
  byId("crc").textContent = fecf.checked ? result?.crc_failures ?? "—" : "关闭";
  const details = byId("warnings");
  details.open = false;
  details.hidden = !result?.warning_count;
  if (!details.hidden) {
    const suffix = result.warning_count > result.warnings.length ? "（显示前 6 条）" : "";
    details.querySelector("summary").textContent = result.warning_count + " 条异常记录" + suffix;
    details.querySelector("ul").replaceChildren(...result.warnings.map(text => {
      const li = document.createElement("li");
      li.textContent = text;
      return li;
    }));
  }
  showRows();
}

function fail(message) {
  render(null, "无法解码", "请检查上方提示。", message);
}

function start(delay = 0) {
  clearTimeout(timer);
  worker?.terminate();
  worker = null;
  lengthInput.min = fecf.checked ? "9" : "7";
  if (!lengthInput.validity.valid) {
    fail("帧长必须是 " + lengthInput.min + " 至 2048 之间的整数。");
    return;
  }
  if (!selected) {
    render(null, "", "载入文件后，在此查看解码结果。");
    return;
  }
  render(null, "正在解码", "正在读取遥测数据…");
  timer = setTimeout(() => {
    try {
      const current = new Worker("worker.js", { type: "module" });
      worker = current;
      current.onerror = () => {
        if (worker === current) fail(instructions);
      };
      current.onmessage = ({ data }) => {
        if (worker !== current) return;
        if (data.progress != null) {
          byId("status").textContent = "正在解码 " + data.progress + "%";
          return;
        }
        current.terminate();
        if (data.error) fail(data.error);
        else render(data.report, data.report.frame_count ? "解码完成" : "无有效帧", "");
      };
      current.postMessage({
        file: selected === sample ? null : selected,
        length: lengthInput.valueAsNumber, asm: asm.checked, fecf: fecf.checked
      });
    } catch {
      fail(instructions);
    }
  }, delay);
}

function select(file) {
  selected = file;
  if (file === sample) {
    lengthInput.value = "1115";
    asm.checked = fecf.checked = true;
  }
  byId("name").textContent = file ? file.name : "拖入 .tm 或 .bin 文件";
  byId("clear").hidden = !file;
  byId("choose").textContent = file ? "更换文件" : "选择文件";
  packets = false;
  start();
}

byId("frameView").onclick = () => { packets = false; showRows(); };
byId("packetView").onclick = () => { packets = true; showRows(); };
byId("choose").onclick = () => picker.click();
byId("sample").onclick = () => select(sample);
byId("clear").onclick = () => select(null);
picker.onchange = () => {
  if (picker.files.length) select(picker.files[0]);
  picker.value = "";
};
lengthInput.oninput = () => start(320);
asm.onchange = fecf.onchange = () => start();
window.ondragover = event => {
  event.preventDefault();
  if (event.dataTransfer.types.includes("Files")) byId("drop").classList.add("over");
};
window.ondragleave = event => {
  if (!event.relatedTarget) byId("drop").classList.remove("over");
};
window.ondrop = event => {
  event.preventDefault();
  byId("drop").classList.remove("over");
  const files = event.dataTransfer.files;
  if (files.length === 1) select(files[0]);
  else if (files.length > 1) {
    select(null);
    fail("请一次拖入一个遥测文件。");
  }
};
if (location.protocol === "file:") fail(instructions);

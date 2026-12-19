"use strict";

let onyxState = null;
let onyxUi = null;
let onyxPainted = null;
let onyxStale = true;
let onyxReadTime = "";
const onyxFields = new Map();
const onyxActions = [];

const onyxNumber = (v, min, max) => /^(0|[1-9]\d*)$/.test(v) &&
    Number(v) >= min && Number(v) <= max;
const onyxAccess = v => ({rw: "可写", ro: "只读或权限不足", missing: "接口不存在"}[v] || "未检测");
const onyxBool = v => /^([1Y])$/.test(v) ? "已开启" : /^([0N])$/.test(v) ? "已关闭" : "不可读";
const onyxConfig = (s, k) => ({y: "已编入", m: "模块", n: "未编入"}[s[`CONFIG_${k}`]] ||
    (s.config_readable === "1" ? "配置未列出" : "编译配置不可读"));
const onyxId = v => typeof v === "string" && /^[A-Za-z0-9_][A-Za-z0-9_.:-]*$/.test(v);
const onyxValue = name => onyxFields.get(name)?.value || "";
const onyxWritable = key => onyxState?.[`${key}_access`] === "rw";
const onyxStats = s => Object.fromEntries((s.onyx_status || "").split(/\s+/)
    .filter(p => /^[a-z_]+=-?\d+$/.test(p)).map(p => p.split("=")));
const onyxF2fs = s => Object.entries(s).filter(([k]) => k.startsWith("f2fs_mount_") &&
    onyxId(k.slice(11))).map(([k, v]) => [k.slice(11), ...v.split("|")]);
const onyxZram = s => Object.keys(s).filter(k => /^zram_\d+_size$/.test(k)).map(k => k.split("_")[1]);
const onyxPolicies = s => Object.entries(s).filter(([k]) => /^policy_\d+$/.test(k))
    .map(([k, v]) => [k.slice(7), ...v.split("|")]);
const onyxFmtMiB = (n, unit = 1048576) => /^\d+$/.test(n || "") ? `${(Number(n) / unit).toFixed(1)} MiB` : "不可读";

function onyxEl(tag, text, className) {
    const el = document.createElement(tag);
    if (text) el.textContent = text;
    if (className) el.className = className;
    return el;
}

function onyxGroup(parent, heading = "") {
    const group = onyxEl("div", "", "tune-group");
    if (heading) group.append(onyxEl("h3", heading, "field-title"));
    const line = onyxEl("div", "", "actions");
    group.append(line); parent.append(group);
    return line;
}

function onyxInput(line, key, label, initial = "", choices = null) {
    const field = onyxEl("label", "", "field");
    const input = onyxEl(choices ? "select" : "input");
    input.id = `onyx-field-${key}`;
    if (choices) {
        for (const [value, name] of choices) {
            const option = onyxEl("option", name);
            option.value = value; input.append(option);
        }
    } else {
        input.type = "text";
        input.inputMode = "numeric";
        input.maxLength = 10;
    }
    input.value = initial;
    field.append(onyxEl("span", label, "label"), input);
    line.append(field);
    onyxFields.set(key, input);
    input.addEventListener("input", renderOnyx);
    input.addEventListener("change", renderOnyx);
    return input;
}

function onyxButton(line, label, args, allowed, dynamicLabel = null) {
    const button = onyxEl("button", label);
    button.type = "button";
    if (args) {
        button.onclick = () => {
            if (!button.disabled) return onyxApply(args());
        };
    }
    onyxActions.push({button, allowed, dynamicLabel});
    line.append(button);
    return button;
}

function onyxOptions(key, pairs) {
    const input = onyxFields.get(key);
    const old = input.value;
    input.replaceChildren(...pairs.map(([value, label]) => {
        const option = onyxEl("option", label);
        option.value = value;
        return option;
    }));
    input.value = pairs.some(([value]) => value === old) ? old : (pairs[0]?.[0] || "");
}

function initOnyx() {
    onyxUi = true;
    const makeSwitch = (group, key, name) => onyxButton(group, name,
        () => [key, onyxBool(onyxState[key === "damon" ? "damon_enabled" : key]) === "已开启" ? "0" : "1"],
        () => onyxWritable(key) && onyxBool(onyxState?.[key === "damon" ? "damon_enabled" : key]) !== "不可读",
        () => `${onyxBool(onyxState?.[key === "damon" ? "damon_enabled" : key]) === "已开启" ? "关闭" : "开启"}${name}`);
    const mem = byId("onyx-switches");
    makeSwitch(onyxGroup(mem, "风驰开机设置"), "autostart", "解锁后自动开启风驰");
    makeSwitch(onyxGroup(mem), "async", "异步回收");
    const qos = onyxGroup(mem, "低延迟内存");
    onyxInput(qos, "headroom", "水位余量（0–50‱）", "0");
    onyxButton(qos, "应用并保存水位余量", () => ["headroom", onyxValue("headroom")],
        () => onyxWritable("headroom") && onyxNumber(onyxValue("headroom"), 0, 50));
    const thp = onyxGroup(mem, "THP");
    onyxInput(thp, "thp", "大页策略", "madvise", [["madvise", "madvise"], ["never", "never"], ["always", "always"]]);
    onyxButton(thp, "应用并保存 THP 策略", () => ["thp", onyxValue("thp")],
        () => onyxWritable("thp") && (onyxState.thp_choices || "").replace(/[\[\]]/g, "").split(/\s+/).includes(onyxValue("thp")));

    const damon = byId("onyx-damon-form");
    makeSwitch(onyxGroup(damon), "damon", "DAMON");
    const dargs = onyxGroup(damon, "冷页与限额");
    const damonFields = [
        ["age", "最小冷页年龄（30–1800 秒）", 30, 1800, "180"],
        ["quota-ms", "时间限额（1–20 ms/周期）", 1, 20, "3"],
        ["quota-mib", "大小限额（4–128 MiB/周期）", 4, 128, "16"],
        ["high", "高水位（‰）", 30, 900, "180"],
        ["mid", "中水位（‰）", 20, 899, "120"],
        ["low", "低水位（‰）", 10, 898, "60"]
    ];
    for (const [key, label] of damonFields) onyxInput(dargs, key, label);
    onyxInput(dargs, "skip", "回收范围", "1", [["1", "优先选：只处理文件页"], ["0", "也允许匿名页"]]);
    const dbuttons = onyxGroup(damon);
    const fill = onyxButton(dbuttons, "填入轻量起点", null, () => onyxState?.damon_access === "rw");
    fill.onclick = () => {
        if (fill.disabled) return;
        for (const [key,,,, initial] of damonFields) onyxFields.get(key).value = initial;
        onyxFields.get("skip").value = "1";
        renderOnyx();
    };
    onyxButton(dbuttons, "应用并保存 DAMON 参数",
        () => ["damon-tune", ...damonFields.map(([key]) => onyxValue(key)), onyxValue("skip")],
        () => onyxWritable("damon_tune") && onyxState.damon_enabled === "N" &&
            damonFields.every(([key,, min, max]) => onyxNumber(onyxValue(key), min, max)) &&
            +onyxValue("high") > +onyxValue("mid") && +onyxValue("mid") > +onyxValue("low"));

    const hints = byId("onyx-hints-form");
    const freq = onyxGroup(hints, "短时频率请求");
    onyxInput(freq, "cpu", "在线 CPU 编号");
    onyxInput(freq, "khz", "频率下限（kHz）");
    onyxInput(freq, "ttl", "毫秒（1–250）", "80");
    onyxButton(freq, "提交短时请求", () => ["freq", onyxValue("cpu"), onyxValue("khz"), onyxValue("ttl")],
        () => onyxWritable("freq") && onyxNumber(onyxValue("cpu"), 0, 4095) && onyxNumber(onyxValue("khz"), 1, 10000000) &&
            onyxNumber(onyxValue("ttl"), 1, 250) && onyxPolicies(onyxState).some(([, cpus, min, max]) =>
                (cpus || "").split(/\s+/).includes(onyxValue("cpu")) && onyxNumber(onyxValue("khz"), +min, +max)));
    const render = onyxGroup(hints, "实际帧样本");
    onyxInput(render, "tid", "渲染线程 TID");
    onyxInput(render, "busy", "本帧 CPU 忙碌（µs）");
    onyxInput(render, "budget", "帧预算（µs）");
    onyxButton(render, "提交一帧", () => ["render", onyxValue("tid"), onyxValue("busy"), onyxValue("budget")],
        () => onyxWritable("render") && onyxNumber(onyxValue("tid"), 1, 2147483647) &&
            onyxNumber(onyxValue("busy"), 1, 1000000) && onyxNumber(onyxValue("budget"), 2000, 100000));
    onyxButton(onyxGroup(hints), "撤销短时提示", () => ["clear"], () => onyxWritable("freq"));

    const zram = byId("onyx-repack-form");
    makeSwitch(onyxGroup(byId("onyx-zram")), "kcompressd", "KCOMPRESSD");
    const batch = onyxGroup(zram, "MEMCOMP/UMMS · 重压缩范围");
    onyxInput(batch, "zram", "设备", "", []);
    onyxInput(batch, "slot", "起始槽位", "0");
    onyxInput(batch, "count", "槽位数（1–4096）", "256");
    const zReady = k => {
        const id = onyxValue("zram");
        return onyxNumber(id, 0, 31) && onyxState?.[`zram_${id}_${k}`] === "rw" &&
            Number(onyxState?.[`zram_${id}_size`]) > 0;
    };
    onyxButton(batch, "重压缩这一批", () => ["repack", onyxValue("zram"), onyxValue("slot"), onyxValue("count")],
        () => zReady("repack") && onyxNumber(onyxValue("slot"), 0, 4294963199) &&
            onyxNumber(onyxValue("count"), 1, 4096) && (+onyxValue("slot") + +onyxValue("count")) * 4096 <= +onyxState[`zram_${onyxValue("zram")}_size`]);
    const mark = onyxGroup(zram);
    const label = onyxEl("label", "", "onyx-confirm");
    const confirm = onyxEl("input"); confirm.type = "checkbox";
    label.append(confirm, onyxEl("span", "我确认标记这个 ZRAM 设备上现有的可标记槽位")); mark.append(label);
    confirm.addEventListener("change", renderOnyx);
    onyxButton(mark, "标记 idle", () => {
        confirm.checked = false;
        return ["zram-idle", onyxValue("zram"), "all-confirmed"];
    }, () => confirm.checked && zReady("idle") && zReady("repack"));
    onyxFields.get("zram").addEventListener("change", () => { confirm.checked = false; renderOnyx(); });

    const io = byId("onyx-io-form");
    makeSwitch(onyxGroup(io), "nodecache", "F2FS 节点缓存");
    const stats = onyxGroup(io);
    onyxInput(stats, "f2fs", "F2FS 挂载点", "", []);
    const f2fsValue = () => onyxF2fs(onyxState || {}).find(([id]) => id === onyxValue("f2fs"))?.[1];
    onyxButton(stats, "切换 F2FS 统计", () => ["f2fs-stat", onyxValue("f2fs"), f2fsValue() === "1" ? "0" : "1"],
        () => onyxId(onyxValue("f2fs")) && onyxState?.[`f2fs_access_${onyxValue("f2fs")}`] === "rw" && binary(f2fsValue()),
        () => f2fsValue() === "1" ? "关闭统计并清零" : "开启 F2FS 统计");
    onyxInput(stats, "f2fs-period", "统计周期（1000–60000 ms）", "3000");
    onyxButton(stats, "应用并保存统计周期", () => ["f2fs-period", onyxValue("f2fs"), onyxValue("f2fs-period")],
        () => onyxId(onyxValue("f2fs")) && onyxState?.[`f2fs_period_${onyxValue("f2fs")}`] === "rw" &&
            onyxNumber(onyxValue("f2fs-period"), 1000, 60000));
}

function renderOnyx() {
    if (!onyxUi || byId("onyx").hidden) return;
    const s = onyxState || {};
    const target = !onyxStale && s.target === "1";
    byId("onyx-target").textContent = onyxStale ? "未读到最新状态。请刷新；写入暂不可用。" :
        target ? `识别为 Onyx · GKI ${s.kernel_release} 公版 #${s.kernel_build_number}。状态快照 ${onyxReadTime}。` :
            `未识别到受支持的 Onyx 公版。当前仅查看状态，快照 ${onyxReadTime}。`;
    if (onyxPainted !== s && onyxState) {
        onyxPainted = s;
        const savedNames = {autostart: "风驰解锁后自启", async: "异步回收", headroom: "水位余量", thp: "THP", damon: "DAMON", "damon-tune": "DAMON 参数", kcompressd: "KCOMPRESSD", nodecache: "F2FS 节点缓存"};
        const savedRows = Object.entries(s).filter(([key]) => key.startsWith("saved_"))
            .filter(([key]) => key !== "saved_count")
            .map(([key, value]) => [savedNames[key.slice(6)] || key.slice(6), value.split(" ").slice(1).join(" ")]);
        rows("onyx-saved", [["开机恢复", `${s.saved_count || "0"} 项已保存`], ...savedRows]);
        const v = onyxStats(s);
        const policies = onyxPolicies(s);
        const swaps = onyxZram(s);
        const filesystems = onyxF2fs(s);
        const erofs = Object.entries(s).filter(([k]) => k.startsWith("erofs_") && onyxId(k.slice(6)));
        onyxOptions("zram", swaps.map(id => [id, `zram${id}`]));
        onyxOptions("f2fs", filesystems.map(([id]) => [id, id]));
        rows("onyx-core", [
            ["AutoFDO", onyxConfig(s, "AUTOFDO_CLANG")],
            ["ThinLTO", onyxConfig(s, "LTO_CLANG_THIN")],
            ["发布构建", s.target === "1" &&
                s.kernel_release === s.build_kernel_release && s.kernel_build_number === s.build_kernel_build &&
                s.build_autofdo === "PASS" && s.build_kmi === "PASS" ?
                `AutoFDO 通过；KMI 新增回归 ${s.build_kmi_new_regressions ?? "0"}（基线已有 ${s.build_kmi_preexisting ?? "未记录"}；Actions ${s.build_actions_run}）` :
                "当前内核没有对应的发布记录"],
            ["风驰挂起回退依赖", `IRQ_WORK ${onyxConfig(s, "IRQ_WORK")} · PM_SLEEP ${onyxConfig(s, "PM_SLEEP")}`],
            ["BORE / 风驰", `${onyxBool(s.bore)} / ${onyxBool(s.hmbird)}`],
            ["KSM 扫描器", s.CONFIG_KSM === "n" ? "已移除；兼容符号不代表扫描器仍存在" : onyxConfig(s, "KSM")],
            ["MGLRU 默认开启", onyxConfig(s, "LRU_GEN_ENABLED")],
            ["MGLRU 当前", /^(0x[0-9a-f]+|\d+)$/i.test(s.mglru_mask || "") ?
                `${onyxBool(String(Number(s.mglru_mask) & 1))} · ${s.mglru_mask}` : "不可读"],
            ["THP 默认 madvise", onyxConfig(s, "TRANSPARENT_HUGEPAGE_MADVISE")],
            ["Onyx 公开策略", onyxConfig(s, "ONYX_PUBLIC_POLICY")]
        ]);
        rows("onyx-memory", [
            ["异步回收", `${onyxBool(s.async)} · ${onyxAccess(s.async_access)}`],
            ["异步回收计数", v.queued === undefined ? "不可读" : `待处理 ${v.queued} · 已重试 ${v.retried} · 回收 ${v.reclaimed} 页`],
            ["低/高水位额外余量", s.headroom ? `${s.headroom}‱ · ${onyxAccess(s.headroom_access)}` : onyxAccess(s.headroom_access)],
            ["系统水位缩放 / 提升", `${s.vm_scale || "—"} / ${s.vm_boost || "—"}`],
            ["THP 当前策略", s.thp ? `${s.thp} · ${onyxAccess(s.thp_access)}` : onyxAccess(s.thp_access)],
            ["可用内存", onyxFmtMiB(s.mem_available_kib, 1024)],
            ["内存 PSI", `${s.psi_some || "—"} / ${s.psi_full || "—"}`]
        ]);
        rows("onyx-damon", [
            ["启用状态", `${onyxBool(s.damon_enabled)} · ${onyxAccess(s.damon_access)}`],
            ["最小冷页年龄", s.damon_min_age ? `${Number(s.damon_min_age) / 1000000} 秒` : "不可读"],
            ["回收限额", s.damon_quota_ms ? `${s.damon_quota_ms} ms、${onyxFmtMiB(s.damon_quota_sz)} / ${s.damon_quota_reset_interval_ms || "—"} ms` : "不可读"],
            ["高 / 中 / 低水位", [s.damon_wmarks_high, s.damon_wmarks_mid, s.damon_wmarks_low].every(Boolean) ?
                [s.damon_wmarks_high, s.damon_wmarks_mid, s.damon_wmarks_low].join(" / ") + " ‰" : "不可读"],
            ["跳过匿名页", onyxBool(s.damon_skip_anon)],
            ["已回收", s.damon_bytes_reclaimed_regions ? `${onyxFmtMiB(s.damon_bytes_reclaimed_regions)} · ${s.damon_nr_reclaimed_regions || "—"} 个区域` : "目前无计数"]
        ]);
        rows("onyx-render", [
            ["Lunar VFAS / Render Hint", onyxAccess(s.render_access)],
            ["频率桥接", onyxAccess(s.freq_access)],
            ["上报记录", v.frames === undefined ? "不可读" : `累计 ${v.frames} 帧 · 快照活动 TGID ${+v.tgid > 0 ? v.tgid : "无"}`],
            ["上次读取的请求下限", +v.floor_khz > 0 ? `${v.floor_khz} kHz · CPU ${v.cpu} · 负载 ${v.load}%` : "无或已到期"],
            ...policies.map(([id, cpus, min, max, now]) => [`CPU 策略 ${id}`, `CPU ${cpus || "—"} · ${min || "—"}–${max || "—"} kHz · 当前 ${now || "—"} kHz`])
        ]);
        // The switch has its own group so refreshing table rows never removes it.
        rows("onyx-zram-data", [
            ["KCOMPRESSD", `${onyxBool(s.kcompressd)} · ${onyxAccess(s.kcompressd_access)}`],
            ...swaps.flatMap(id => {
                const p = `zram_${id}_`;
                const [original, compressed, pool] = (s[`${p}stats`] || "").split(/\s+/);
                return [[`zram${id} · 重压缩`, `${onyxAccess(s[`${p}repack`])} · 设备 ${onyxFmtMiB(s[`${p}size`])}`],
                    [`zram${id} · 原始 / 压缩 / 占用`, `${onyxFmtMiB(original)} / ${onyxFmtMiB(compressed)} / ${onyxFmtMiB(pool)}`],
                    [`zram${id} · 压缩算法`, `${s[`${p}primary`] || "—"} · 次级 ${s[`${p}codec`] || "未读到"}`]];
            }),
            ...(!swaps.length ? [["ZRAM 设备", "未发现"]] : [])
        ]);
        rows("onyx-io", [
            ["F2FS 节点缓存", `${onyxBool(s.nodecache)} · ${onyxAccess(s.nodecache_access)}`],
            ["增强 I/O", ["ro", "rw"].includes(s.render_access) ?
                (+v.tgid > 0 ? `快照有渲染 TGID ${v.tgid}，不代表发生了 I/O` : "接口存在，等待实际渲染提示") : "未检测到渲染接口"],
            ["F2FS I/O 统计", onyxConfig(s, "F2FS_IOSTAT")],
            ...filesystems.flatMap(([name, enabled, period]) => {
                const readings = (s[`f2fs_stats_${name}`] || "").split(/\s+/)
                    .filter(v => /^(READ|WRITE):\d+:\d+$/.test(v)).map(v => v.split(":"));
                return [[name, `${onyxBool(enabled)} · ${(period && `${period} ms`) || "周期不可读"}`],
                    ...readings.map(([kind, bytes, ops]) => [`${name} · FS 数据${kind === "READ" ? "读" : "写"}`,
                        `${onyxFmtMiB(bytes)} · ${ops} 次`])];
            }),
            ["EROFS I/O 统计", onyxConfig(s, "ONYX_EROFS_IOSTAT")],
            ...erofs.map(([key, data]) => {
                const values = new Map(data.split(/\s+/).map(p => p.split(":")));
                return [key.slice(6), values.has("submitted_bios") ?
                    `提交 ${values.get("submitted_bios")} · 完成 ${values.get("completed_bios")} · 失败 ${values.get("failed_bios")} · ${onyxFmtMiB(values.get("submitted_bytes"))}` : "计数不可读"];
            }),
            ...(!erofs.length ? [["EROFS 挂载点统计", "未发现可读实例"]] : [])
        ]);
    }
    for (const {button, allowed, dynamicLabel} of onyxActions) {
        if (dynamicLabel) button.textContent = dynamicLabel();
        button.disabled = pending || !target || !allowed();
    }
}

async function readOnyx() {
    if (!onyxUi) initOnyx();
    try {
        const next = parse(await run("onyx status"));
        if (next.onyx_protocol !== "1" || !binary(next.target)) throw new Error("未收到 Onyx 检测结果。");
        onyxState = next;
        onyxStale = false;
        onyxReadTime = new Date().toLocaleTimeString();
    } catch (error) {
        onyxStale = true;
        throw error;
    } finally {
        renderOnyx();
    }
}

function onyxApply(args) {
    if (onyxStale || onyxState?.target !== "1" || !args.every(onyxId)) {
        notify("节点状态或输入无效；请刷新。", true);
        return;
    }
    return perform(async () => {
        let message, failure;
        try { message = await run(`onyx ${args.join(" ")}`); }
        catch (error) { failure = error; }
        await readOnyx();
        if (failure) throw failure;
        byId("output").textContent = message;
        notify(message || "已重新读取 Onyx 状态。");
    });
}


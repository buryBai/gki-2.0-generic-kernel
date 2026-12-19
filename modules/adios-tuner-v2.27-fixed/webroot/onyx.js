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
const onyxF2fs = s => Object.entries(s).filter(([k]) => k.startsWith("f2fs_mount_") &&
    onyxId(k.slice(11))).map(([k, v]) => [k.slice(11), ...v.split("|")]);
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
        const savedNames = {autostart: "风驰解锁后自启", async: "异步回收", damon: "DAMON", "damon-tune": "DAMON 参数"};
        const savedRows = Object.entries(s).filter(([key]) => key.startsWith("saved_"))
            .filter(([key]) => ["saved_autostart", "saved_async", "saved_damon", "saved_damon-tune"].includes(key))
            .map(([key, value]) => [savedNames[key.slice(6)] || key.slice(6), value.split(" ").slice(1).join(" ")]);
        rows("onyx-saved", [["开机恢复", `${s.saved_count || "0"} 项已保存`], ...savedRows]);
        const filesystems = onyxF2fs(s);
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
            ["MGLRU 默认开启", onyxConfig(s, "LRU_GEN_ENABLED")],
            ["MGLRU 当前", /^(0x[0-9a-f]+|\d+)$/i.test(s.mglru_mask || "") ?
                `${onyxBool(String(Number(s.mglru_mask) & 1))} · ${s.mglru_mask}` : "不可读"],
            ["异步回收默认开启", `${onyxBool(s.async)} · ${onyxAccess(s.async_access)}`],
            ["KCOMPRESSD / MEMCOMP", `${onyxBool(s.kcompressd)} · ${onyxAccess(s.kcompressd_access)}`],
            ["F2FS 节点缓存", `${onyxBool(s.nodecache)} · ${onyxAccess(s.nodecache_access)}`],
            ["F2FS 统计挂载点", filesystems.length ? `${filesystems.filter(([, enabled]) => enabled === "1").length}/${filesystems.length} 个已开启` : "未发现挂载点"],
            ["Onyx 公开策略", onyxConfig(s, "ONYX_PUBLIC_POLICY")]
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
        // The switch has its own group so refreshing table rows never removes it.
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


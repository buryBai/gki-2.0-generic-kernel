"use strict";

const moduleScript = "/data/adb/modules/adios_tuner/apply.sh";
const byId = id => document.getElementById(id);
const controllers = ["bbr3", "bic", "cdg", "dctcp", "htcp", "vegas", "westwood", "yeah", "illinois"];
const schedulers = ["adios", "bfq", "kyber", "mq-deadline", "none"];
const qdiscChoices = ["fq", "fq_codel", "cake", "pfifo_fast"];
const boreTuning = [
    ["bore_fork_atavistic", "派生任务祖先继承", 3],
    ["bore_penalty_offset", "突发惩罚偏移", 64],
    ["bore_penalty_scale", "突发惩罚缩放", 4095],
    ["bore_score_rounding", "评分舍入", 1],
    ["bore_smoothness_long", "惩罚上升平滑", 1],
    ["bore_smoothness_short", "惩罚下降平滑", 1],
    ["bore_cache_lifetime", "派生评分缓存时长", 4294967295, " ns"]
].map(([key, label, max, unit = ""]) => ({key, id: key.replace(/_/g, "-"), label, max, unit}));
const drafts = new Set();
let status = {};
let live = {};
let liveState = "waiting";
let liveTime = "";
let config = null;
let pending = false;
let livePoll = null;
let callbackId = 0;
let liveTimer;
let noticeTimer;
const hmbirdDisplayed = {};
const hmbirdYieldPattern = /^([01]) (30|60|90|120) ([1-9]|1[0-9]|20)$/;

function themeName() {
    const saved = document.documentElement.dataset.theme;
    if (saved === "light" || saved === "dark") return saved;
    return window.matchMedia && window.matchMedia("(prefers-color-scheme: dark)").matches ? "dark" : "light";
}

function updateThemeButton() {
    const button = byId("theme-toggle");
    if (!button) return;
    const dark = themeName() === "dark";
    button.textContent = dark ? "☀" : "☾";
    button.setAttribute("aria-label", dark ? "切换到白色主题" : "切换到黑色主题");
    button.title = dark ? "切换到白色主题" : "切换到黑色主题";
}

function setTheme(next) {
    const theme = next === "dark" ? "dark" : "light";
    document.documentElement.dataset.theme = theme;
    try { localStorage.setItem("onyx-tuner-theme", theme); } catch (_) { /* WebView storage may be unavailable. */ }
    updateThemeButton();
}

function livePageVisible() {
    return !document.hidden && byId("logs").hidden;
}

function scheduleLive() {
    clearTimeout(liveTimer);
    if (!livePageVisible() || !status.kernel || pending || livePoll) return;
    liveTimer = setTimeout(pollLive, 2500);
}

async function pollLive() {
    if (!livePageVisible() || !status.kernel || pending || livePoll) return;
    clearTimeout(liveTimer);
    livePoll = updateLive();
    try {
        await livePoll;
    } finally {
        livePoll = null;
        scheduleLive();
    }
}

async function updateLive() {
    try {
        receiveLive(parse(await run("live")));
    } catch {
        markLiveStale();
    }
}

function receiveLive(next) {
    if (!["bore", "cc", "hmbird"].every(key => key in next)) {
        throw new Error("未收到实时状态。");
    }
    live = next;
    liveState = "fresh";
    liveTime = new Date().toLocaleTimeString();
    renderLive();
}

function markLiveStale() {
    liveState = "stale";
    renderLive();
}

document.addEventListener("visibilitychange", () => {
    renderLiveChip();
    if (livePageVisible()) pollLive();
    else scheduleLive();
});

function run(command) {
    return new Promise((resolve, reject) => {
        const bridge = window.ksu;
        if (!bridge || typeof bridge.exec !== "function") {
            reject(new Error("请从支持模块 WebUI 的管理器打开。"));
            return;
        }
        const callback = `tunerExec_${Date.now()}_${++callbackId}`;
        const timer = setTimeout(() => finish(new Error("管理器响应超时，请刷新读取实际状态。")),
            command === "diagnostics" ? 25000 : 12000);
        function finish(error, output) {
            clearTimeout(timer);
            delete window[callback];
            if (error) reject(error);
            else resolve(output);
        }
        function result(code, stdout, stderr) {
            const output = String(stdout || "").trim();
            const error = String(stderr || "").trim();
            if (Number(code) !== 0) finish(new Error([output, error].filter(Boolean).join("\n") || `退出码 ${code}`));
            else finish(null, output);
        }
        window[callback] = result;
        try {
            const returned = bridge.exec(`/system/bin/sh ${moduleScript} ${command}`, "{}", callback);
            if (returned && typeof returned.then === "function") {
                returned.then(data => result(data.errno, data.stdout, data.stderr), err => finish(err));
            } else if (returned && typeof returned === "object" && "errno" in returned) {
                result(returned.errno, returned.stdout, returned.stderr);
            } else if (typeof returned === "string" &&
                ((command === "stat" && returned.startsWith("kernel=")) || (command === "live" && returned.includes("hmbird=")) ||
                    (command === "onyx status" && returned.startsWith("onyx_protocol=")) ||
                    (command === "diagnostics" && returned.startsWith("report_path=")))) {
                finish(null, returned.trim());
            }
        } catch (err) { finish(err); }
    });
}

function parse(text) {
    const data = Object.create(null);
    for (const line of text.split("\n")) {
        const split = line.indexOf("=");
        if (split > 0) data[line.slice(0, split)] = line.slice(split + 1).trim();
    }
    return data;
}

function notify(message, failure = false) {
    const notice = byId("notice");
    clearTimeout(noticeTimer);
    notice.textContent = message;
    notice.className = failure ? "hint bad" : "hint";
    notice.dataset.kind = failure ? "error" : "success";
    noticeTimer = setTimeout(() => {
        notice.textContent = "";
        notice.className = "hint";
        delete notice.dataset.kind;
    }, failure ? 4000 : 1800);
}

async function perform(task) {
    if (pending) return;
    pending = true;
    clearTimeout(liveTimer);
    renderControls();
    try {
        // Keep edits enabled during polls and serialize user actions behind the active read.
        if (livePoll) await livePoll;
        await task();
        if (!byId("features").hidden && config === null && status.kernel) await readCapabilities();
    } catch (error) {
        byId("output").textContent = error.message;
        notify(error.message, true);
    } finally {
        pending = false;
        renderControls();
        scheduleLive();
    }
}

async function readStatus() {
    try {
        const next = parse(await run("stat"));
        if (!next.kernel) throw new Error("状态读取失败，未收到内核版本。");
        status = next;
        receiveLive(next);
        render();
    } catch (error) {
        markLiveStale();
        throw error;
    }
}

async function readCapabilities() {
    config = parse(await run("caps"));
    renderCapabilities();
}

function act(command, {reset = "", readback} = {}) {
    return perform(async () => {
        const request = typeof command === "function" ? command() : command;
        if (!request) throw new Error("当前状态不可用，请刷新后重试。");
        notify("正在应用…");
        let result;
        let failure;
        try {
            result = await run(request);
        } catch (error) {
            failure = error;
        }
        if (reset) drafts.delete(reset);
        try {
            await readStatus();
        } catch (error) {
            failure = new Error([failure?.message || result, error.message].filter(Boolean).join("\n"));
        }
        const actual = readback ? readback() : "";
        if (failure) {
            throw new Error([failure.message, actual].filter(Boolean).join("\n"));
        }
        byId("output").textContent = [result, actual].filter(Boolean).join("\n") || "操作完成";
        notify(actual || result.split("\n")[0] || "操作完成");
    });
}

function rows(id, items) {
    const fragment = document.createDocumentFragment();
    for (const [label, value] of items) {
        const line = document.createElement("div");
        line.className = "line";
        for (const text of [label, value]) {
            const span = document.createElement("span");
            span.textContent = text;
            line.append(span);
        }
        fragment.append(line);
    }
    byId(id).replaceChildren(fragment);
}

function capability(key, observed) {
    const state = config && config[`CONFIG_${key}`];
    if (state === "y") return "内置";
    if (state === "m") return "模块";
    if (state === "n") return "未编入";
    if (observed) return "检测到运行接口";
    if (config === null) return "编译配置尚未读取";
    return config && config.config_readable ? "未发现配置项" : "配置不可读";
}

function tokens(value) { return (value || "").split(/\s+/).filter(Boolean); }
function active(raw) { return (raw.match(/\[([^\]]+)\]/) || [])[1] || ""; }
function diskRows() { return Object.entries(status).filter(([key]) => key.startsWith("disk_")); }
function binary(value) { return value === "0" || value === "1"; }
function decimal(value) { return typeof value === "string" && /^(0|[1-9][0-9]*)$/.test(value); }
function validDecimal(value, max) { return decimal(value) && Number(value) <= max; }
function mib(value, unit) {
    return /^\d+$/.test(value || "") ? `${(Number(value) / unit).toFixed(1)} MiB` : "—";
}

function hmbirdLabel() {
    if (liveState === "stale") return "状态读取失败";
    switch (live.hmbird) {
        case "0": return "已关闭";
        case "1": return "已开启";
        case "missing": return "未检测到接口";
        case "unreadable": return "接口不可读";
        case "unknown": return "状态值不受支持";
        default: return "读取中";
    }
}

function validMisfit(value) {
    return /^[1-9][0-9]{0,3}$/.test(value) && Number(value) <= 1024;
}

function displayHmbirdValue(name, value) {
    if (hmbirdDisplayed[name] === value) return;
    byId(`hmbird-${name}`).value = value;
    hmbirdDisplayed[name] = value;
}

function hmbirdPreemptLabel(value) {
    return value === "1" ? "按任务标签优先级" : "默认策略";
}

function hmbirdYieldLabel([, enabled, fps, room]) {
    return `${enabled === "1" ? "开启" : "关闭"} · ${fps} FPS · ${Number(room) * 5} µs`;
}

function renderHmbird() {
    const online = liveState === "fresh" && binary(live.hmbird);
    metric("hmbird-state", hmbirdLabel());
    metric("hmbird-panel-state", hmbirdLabel());
    let detail = "";
    if (liveState === "stale") {
        detail = "实时读取失败。状态恢复后可继续调校。";
    } else if (live.hmbird === "missing") {
        detail = "当前内核未提供风驰控制接口。";
    } else if (online) {
        if (live.hmbird_switch_writable !== "1") detail = "当前管理器无法写入风驰开关。";
        else if (live.hmbird_heartbeat === "disabled") detail = "内核心跳保护已关闭。";
        else if (live.hmbird_heartbeat !== "enabled") detail = "内核心跳接口不可用。";
        else if (live.hmbird === "1" && live.hmbird_managed === "1") {
            const age = Number(live.hmbird_feed_age);
            detail = age < 1 ? "开机服务正在喂心跳，最近一次不到 1 秒前。" : `开机服务正在喂心跳，最近一次约 ${age} 秒前。`;
        } else if (live.hmbird === "1") detail = "未收到开机服务的近期心跳记录。";
        else if (live.hmbird_service_ready !== "1") detail = "心跳服务未就绪。覆盖安装后，请重新启动到支持风驰的内核。";
        else detail = "心跳服务已就绪。";
    }
    byId("hmbird-detail").textContent = detail;
    const mainState = byId("hmbird-main-state");
    const dot = byId("hmbird-status-dot");
    const mainToggle = byId("hmbird-main-toggle");
    if (mainState) mainState.textContent = hmbirdLabel();
    if (dot) {
        dot.dataset.status = liveState === "stale" || live.hmbird === "missing" ? "error" :
            live.hmbird === "1" ? "on" : live.hmbird === "0" ? "off" : "unknown";
    }
    if (mainToggle) {
        const enabled = live.hmbird === "1";
        mainToggle.setAttribute("aria-pressed", String(enabled));
        mainToggle.disabled = pending || !(enabled ? hmbirdSwitchReady(true) : hmbirdSwitchReady(false));
        mainToggle.title = enabled ? "关闭风驰" : "开启风驰";
        mainToggle.setAttribute("aria-label", enabled ? "关闭风驰" : "开启风驰");
    }
    const heartbeat = byId("heartbeat-state");
    const heartbeatAge = byId("heartbeat-age");
    const service = byId("service-state");
    const permission = byId("permission-state");
    if (heartbeat) {
        const heartbeatText = liveState === "stale" ? "读取失败" :
            live.hmbird_heartbeat === "disabled" ? "未启用" :
            live.hmbird_heartbeat === "enabled" && live.hmbird_managed === "1" ? "正常" :
            live.hmbird_heartbeat === "enabled" ? "超时" : "不可用";
        heartbeat.textContent = heartbeatText;
        heartbeat.className = heartbeatText === "正常" ? "good" : heartbeatText === "超时" || heartbeatText === "读取失败" ? "bad" : "";
    }
    if (heartbeatAge) heartbeatAge.textContent = decimal(live.hmbird_feed_age) ? `最近 ${live.hmbird_feed_age} 秒` :
        live.hmbird_managed === "1" ? "服务已接管" : "暂无心跳记录";
    if (service) {
        service.textContent = live.hmbird_service_ready === "1" ? "服务正常" : liveState === "fresh" ? "服务未运行" : "读取中";
        service.className = live.hmbird_service_ready === "1" ? "good" : "";
    }
    if (permission) permission.textContent = live.hmbird_switch_writable === "1" ? "可写" : "权限不足或只读";
    const policy = byId("current-policy");
    const yieldValue = byId("current-yield");
    if (policy) policy.textContent = binary(live.hmbird_preempt) ? hmbirdPreemptLabel(live.hmbird_preempt) : "不可读";
    if (yieldValue) yieldValue.textContent = hmbirdYieldPattern.test(live.hmbird_yield || "") ? hmbirdYieldLabel(hmbirdYieldPattern.exec(live.hmbird_yield)) : "默认 / 不可读";
    const bootPolicy = "解锁后可手动开启，自动开启设置位于 Onyx 页面。";
    byId("hmbird-switch-note").textContent = online && live.hmbird_disable_mode === "next-boot" ?
        `${bootPolicy} 此内核开启风驰后需重启才能关闭。` : bootPolicy;

    const preemptAvailable = online && binary(live.hmbird_preempt);
    const yieldParams = online && hmbirdYieldPattern.exec(live.hmbird_yield);
    const misfitAvailable = online && validMisfit(live.hmbird_misfit);
    byId("hmbird-tuning").hidden = !online;
    byId("hmbird-preempt-panel").hidden = !preemptAvailable;
    byId("hmbird-yield-panel").hidden = !yieldParams;
    byId("hmbird-misfit-panel").hidden = !misfitAvailable;
    byId("hmbird-tune-note").textContent = preemptAvailable || yieldParams || misfitAvailable ?
        `${live.hmbird === "0" ? "开启风驰后可应用调校。" : ""}应用并回读成功后保存，模块下次启用风驰时恢复。` :
        "当前内核没有开放可识别的调校项。";

    if (preemptAvailable) {
        displayHmbirdValue("preempt", live.hmbird_preempt);
        const saved = live.hmbird_preempt_saved;
        byId("hmbird-preempt-current").textContent =
            `当前使用${hmbirdPreemptLabel(live.hmbird_preempt)}${live.hmbird_preempt_writable === "1" ? "" : "（只读）"} · ${binary(saved) ? `已保存 ${hmbirdPreemptLabel(saved)}` : "尚未保存"}`;
    }
    if (yieldParams) {
        const [, enabled, fps, room] = yieldParams;
        if (hmbirdDisplayed.yield !== live.hmbird_yield) {
            byId("hmbird-yield-enable").value = enabled;
            byId("hmbird-yield-fps").value = fps;
            byId("hmbird-yield-room").value = String(Number(room) * 5);
            hmbirdDisplayed.yield = live.hmbird_yield;
        }
        const saved = hmbirdYieldPattern.exec(live.hmbird_yield_saved);
        byId("hmbird-yield-current").textContent =
            `当前${hmbirdYieldLabel(yieldParams)}${live.hmbird_yield_writable === "1" ? "" : "（只读）"} · ${saved ? `已保存 ${hmbirdYieldLabel(saved)}` : "尚未保存"}`;
    }
    if (misfitAvailable) {
        displayHmbirdValue("misfit", live.hmbird_misfit);
        const saved = live.hmbird_misfit_saved;
        byId("hmbird-misfit-current").textContent =
            `当前 ${live.hmbird_misfit}${live.hmbird_misfit_writable === "1" ? "" : "（只读）"} · ${validMisfit(saved) ? `已保存 ${saved}` : "尚未保存"}`;
    }
}

function liveDetail(text) {
    if (liveState === "waiting") return "等待读取状态";
    if (liveState === "stale") return `上次读取（已过期） · ${text}`;
    return text;
}

function liveMetric(text) {
    if (liveState === "waiting") return "读取中";
    return liveState === "stale" ? "状态已过期" : text;
}

function writable(key) { return liveState === "fresh" && live[`${key}_writable`] === "1"; }
function readOnly(key) { return live[`${key}_writable`] === "1" ? "" : "（只读）"; }

function savedToggle(target) {
    if (target === "1") return "开机设置：开启";
    if (target === "0") return "开机设置：关闭";
    return "未保存开机设置";
}

function boreState() {
    if (!binary(live.bore)) return "开关接口不可用";
    return live.bore === "1" ? "已开启" : "已关闭";
}

function bbrRegistration() {
    if (!live.cc_available) return "算法注册表不可读";
    return tokens(live.cc_available).includes("bbr3") ? "BBR3 已注册" : "BBR3 未注册";
}

function bbrBootSetting() {
    if (!binary(live.bbr3_target)) return "未保存开机设置";
    return `开机设置：${live.bbr3_target === "1" ? "bbr3" : "cubic"}`;
}

function mglruState() {
    const mask = /^(0x[0-9a-f]+|[0-9]+)$/i.test(live.mglru_mask) ? ` · 掩码 ${live.mglru_mask}` : "";
    if (!binary(live.mglru)) return `运行状态不可读${mask}`;
    return `${live.mglru === "1" ? "已开启" : "已关闭（TTL 暂不生效）"}${mask}`;
}

function displayDraft(id, value) {
    const input = byId(id);
    if (!drafts.has(id) && input.value !== value) input.value = value;
}

function trackDraft(id) {
    const input = byId(id);
    input.addEventListener(input.tagName === "SELECT" ? "change" : "input", () => {
        drafts.add(id);
        renderControls();
    });
}

function numberDetail(key, current, saved, unit = "") {
    const now = current ? `当前 ${current}${unit}${readOnly(key)}` : "当前值不可读";
    const target = saved ? `开机保存 ${saved}${unit}` : "未保存开机设置";
    return liveDetail(`${now} · ${target}`);
}

function renderTuning() {
    const qdisc = live.qdisc || "";
    const currentOption = byId("qdisc-live-option");
    // Keep an unlisted kernel value visible without treating it as a supported write target.
    const unlisted = Boolean(qdisc) && !qdiscChoices.includes(qdisc);
    const specialValue = unlisted ? qdisc : "";
    const specialLabel = unlisted ? `${qdisc}（当前，无法手动选择）` :
        liveState === "waiting" ? "等待读取状态" : "当前队列不可读";
    if (currentOption.value !== specialValue) currentOption.value = specialValue;
    if (currentOption.textContent !== specialLabel) currentOption.textContent = specialLabel;
    currentOption.hidden = Boolean(qdisc) && !unlisted;
    const qdiscTarget = qdiscChoices.includes(live.qdisc_target) ? `开机保存 ${live.qdisc_target}` : "未保存开机设置";
    byId("qdisc-current").textContent = liveDetail(`${qdisc ? `当前 ${qdisc}${readOnly("qdisc")}` : "当前队列不可读"} · ${qdiscTarget}`);

    const ttl = decimal(live.ttl) ? live.ttl : "";
    const ttlTarget = validDecimal(live.ttl_target, 60000) ? live.ttl_target : "";
    byId("ttl-current").textContent = numberDetail("ttl", ttl, ttlTarget, " ms");
    byId("mglru-state").textContent = liveDetail(`${mglruState()}${binary(live.mglru) ? readOnly("mglru") : ""} · ${savedToggle(live.mglru_target)}`);
    if (liveState !== "stale") {
        displayDraft("qdisc", qdisc);
        displayDraft("ttl", ttl);
    }

    for (const {key, id, max, unit} of boreTuning) {
        const current = validDecimal(live[key], max) ? live[key] : "";
        const saved = validDecimal(live[`${key}_saved`], max) ? live[`${key}_saved`] : "";
        byId(`${id}-current`).textContent = numberDetail(key, current, saved, unit);
        if (liveState !== "stale") displayDraft(id, current);
    }
}

function renderCapabilities() {
    const backing = status.backing === "none" ? "未配置后端" : (status.backing || "后端状态不可读");
    rows("cpu-caps", [
        ["BORE", `${capability("SCHED_BORE")} · ${liveDetail(boreState())}`],
        ["风驰 · HMBIRD", `${capability("HMBIRD_SCHED", liveState === "fresh" && binary(live.hmbird))} · ${hmbirdLabel()}`]
    ]);
    const adiosAvailable = diskRows().some(([, raw]) => tokens(raw.replace(/[\[\]]/g, "")).includes("adios"));
    rows("io-caps", [["ADIOS", `${capability("MQ_IOSCHED_ADIOS", adiosAvailable)}${adiosAvailable ? " · 可选" : ""}`]]);
    rows("memory-caps", [
        ["MGLRU", `${capability("LRU_GEN")} · ${liveDetail(mglruState())}`],
        ["ZRAM 写回", `${capability("ZRAM_WRITEBACK", status.writeback)} · ${backing}`],
        ["ZRAM 多级压缩", `${capability("ZRAM_MULTI_COMP", status.multicomp)}${status.recomp ? ` · ${status.recomp}` : ""}`],
        ["F2FS LZ4HC", capability("F2FS_FS_LZ4HC")],
        ["F2FS ZSTD", capability("F2FS_FS_ZSTD")]
    ]);
    rows("queue-caps", [
        ["当前默认", liveDetail(live.qdisc || "队列接口不可读")],
        ...["fq", "fq_codel", "cake"].map(name => [name.toUpperCase(), capability(`NET_SCH_${name.toUpperCase()}`)])
    ]);
    const available = tokens(live.cc_available);
    rows("tcp-caps", [
        ["当前默认", liveDetail(live.cc || "默认算法不可读")],
        ...controllers.map(name => {
            const registered = name === "bbr3" ? bbrRegistration() : available.includes(name) ? "已注册" : "";
            return [name.toUpperCase(), `${capability(`TCP_CONG_${name.toUpperCase()}`)}${registered ? ` · ${liveDetail(registered)}` : ""}`];
        })
    ]);
    byId("config-source").textContent = config === null ? "等待查询内核编译配置。" :
        config.config_readable ? "编译能力来自内核配置。" : "未能读取内核编译配置。";
}

function metric(id, value) {
    const element = byId(id);
    if (element.textContent !== value) element.textContent = value;
}

function renderLive() {
    metric("bore-state", liveMetric(boreState()));
    metric("tcp-state", liveMetric(live.cc || "接口不可读"));
    byId("bore-detail").textContent = liveDetail(`当前${boreState()}${binary(live.bore) ? readOnly("bore") : ""} · ${savedToggle(live.bore_target)}`);
    byId("bbr-detail").textContent = liveDetail(bbrRegistration());
    byId("bbr-control-state").textContent = liveDetail(`当前默认 ${live.cc ? `${live.cc}${readOnly("cc")}` : "不可读"} · ${bbrRegistration()} · ${bbrBootSetting()}`);
    byId("bbr-allowed").textContent = liveDetail(`普通进程可选算法：${live.cc_allowed || "列表不可读"}`);
    renderHmbird();
    renderTuning();
    renderControls();
    renderLiveChip();
    if (!byId("features").hidden) renderCapabilities();
}

function renderLiveChip() {
    const chip = byId("live-chip");
    chip.hidden = !byId("logs").hidden;
    chip.dataset.state = liveState;
    chip.dataset.live = String(liveState === "fresh" && livePageVisible());
    if (liveState === "stale") {
        chip.textContent = status.kernel ? "实时读取失败 · 将重试" : "状态读取失败 · 请刷新";
    } else if (liveState === "fresh") {
        chip.textContent = `${livePageVisible() ? "实时状态" : "实时读取已暂停"} · ${liveTime}`;
    } else {
        chip.textContent = "等待读取状态";
    }
}

function render() {
    byId("kernel").textContent = status.kernel ? `${status.kernel} / HMBIRD` : "正在连接管理器";
    const disks = diskRows();
    const modes = new Set(disks.map(([, value]) => active(value)).filter(Boolean));
    byId("scheduler").textContent = [...modes].join(" / ") || "未读取到";
    const adiosDisks = disks.filter(([, raw]) => active(raw) === "adios");
    const adiosAvailable = disks.some(([, raw]) => tokens(raw.replace(/[\[\]]/g, "")).includes("adios"));
    const adiosDetail = adiosDisks.map(([key]) => {
        const disk = key.slice(5);
        const version = status[`adios_version_${disk}`];
        return `${disk} · ${version ? `ADIOS ${version}` : "ADIOS 版本不可读"}`;
    }).join(" / ");
    byId("adios-detail").textContent = adiosDetail || (adiosAvailable ? "ADIOS 可选，切换后读取版本" : "");
    byId("ahead-detail").textContent = adiosDisks.map(([key]) => {
        const disk = key.slice(5);
        return `${disk} · ${status[`ahead_${disk}`] || "—"} KiB`;
    }).join(" / ");
    const [original, compressed, resident] = tokens(status.zram_stats);
    const ratio = Number(original) > 0 && /^\d+$/.test(compressed || "") ? `${(100 * Number(compressed) / Number(original)).toFixed(1)}%` : "—";
    rows("zram", [
        ["压缩算法", status.zram_algorithm || "—"], ["逻辑容量", mib(status.zram_size, 1048576)],
        ["RAM 实际占用", mib(resident, 1048576)], ["原始数据量", mib(original, 1048576)],
        ["压缩数据量", mib(compressed, 1048576)], ["压缩后 / 原始", ratio],
        ["zram0 的 Swap 已用", mib(status.zram_swap, 1024)],
        ["系统 Swap 已用 / 总量", `${mib(status.swap_used, 1024)} / ${mib(status.swap_total, 1024)}`]
    ]);
    byId("zram-note").textContent = "容量和占用以 MiB 显示。负的 Swap 优先级属于调度信息，容量统计只读取 Size 和 Used。";
    byId("sched-note").textContent = disks.map(([key, value]) => `${key.slice(5)} · ${active(value) || "—"}`).join("  /  ");
}

function boreReady() { return writable("bore") && binary(live.bore); }
function bbrTarget() { return live.cc === "bbr3" ? 0 : 1; }
function bbrReady(target = bbrTarget()) {
    const algorithm = target === 1 ? "bbr3" : "cubic";
    return writable("cc") && Boolean(live.cc) && tokens(live.cc_available).includes(algorithm);
}
function qdiscReady() { return writable("qdisc") && Boolean(live.qdisc); }
function mglruReady() { return writable("mglru") && binary(live.mglru); }
function ttlReady() { return writable("ttl") && decimal(live.ttl); }
function ttlCanApply(value, enableMglru) {
    return ttlReady() && validDecimal(value, 60000) &&
        (value === "0" || (enableMglru ? mglruReady() : live.mglru === "1"));
}
function boreParameterReady({key, max}) { return writable(key) && validDecimal(live[key], max); }

function hmbirdSwitchReady(enabled) {
    if (enabled && live.hmbird_disable_mode !== "immediate") return false;
    return writable("hmbird_switch") && live.hmbird === (enabled ? "1" : "0") &&
        (enabled || (live.hmbird_heartbeat === "enabled" && live.hmbird_service_ready === "1"));
}

function hmbirdTuningReady(key, valid) {
    return writable(`hmbird_${key}`) && live.hmbird === "1" && valid(live[`hmbird_${key}`]);
}

function runtimeReadback(key, isValid, unit = "") {
    if (liveState !== "fresh") return "";
    return isValid(live[key]) ? `当前回读 ${live[key]}${unit}` : "当前回读值不可用";
}

function renderNumberInput(id, max, ready) {
    const input = byId(id);
    const valid = validDecimal(input.value, max);
    const invalid = drafts.has(id) && !valid;
    input.disabled = pending || !ready;
    input.setAttribute("aria-invalid", String(invalid));
    byId(`${id}-validation`).hidden = !invalid;
    return ready && valid;
}

function renderControls() {
    if (typeof renderOnyx === "function") renderOnyx();
    const setButton = (id, label, ready) => {
        const button = byId(id);
        if (label) button.textContent = label;
        button.disabled = pending || !ready;
    };
    const disks = diskRows();
    const choices = new Set(disks.flatMap(([, raw]) => tokens(raw.replace(/[\[\]]/g, ""))));
    const box = byId("sched-buttons");
    for (const name of schedulers) {
        const button = box.querySelector(`[data-scheduler="${name}"]`);
        button.hidden = !choices.has(name);
        button.disabled = pending || !choices.has(name);
        button.classList.toggle("selected", disks.some(([, raw]) => active(raw) === name));
    }
    setButton("bore-btn", binary(live.bore) ? live.bore === "1" ? "关闭 BORE" : "开启 BORE" : "切换 BORE", boreReady());
    setButton("bbr-btn", live.cc === "bbr3" ? "切回 cubic" : "启用 BBR3", bbrReady());
    setButton("opt", null, disks.some(([, raw]) => active(raw) === "adios"));
    byId("qdisc").disabled = pending || !qdiscReady();
    setButton("qdisc-btn", null, qdiscReady() && qdiscChoices.includes(byId("qdisc").value));
    setButton("mglru-btn", binary(live.mglru) ? live.mglru === "1" ? "关闭 MGLRU" : "开启 MGLRU" : "切换 MGLRU", mglruReady());
    const ttlValue = byId("ttl").value;
    const enableMglru = live.mglru === "0" && ttlValue !== "0";
    const ttlInputReady = renderNumberInput("ttl", 60000, ttlReady());
    setButton("ttl-btn", enableMglru ? "开启 MGLRU 并设置 TTL" : "设置 TTL", ttlInputReady && ttlCanApply(ttlValue, enableMglru));
    for (const field of boreTuning) {
        setButton(`${field.id}-apply`, null, renderNumberInput(field.id, field.max, boreParameterReady(field)));
    }
    setButton("hmbird-on", null, hmbirdSwitchReady(false));
    byId("hmbird-off").hidden = live.hmbird_disable_mode !== "immediate";
    setButton("hmbird-off", null, hmbirdSwitchReady(true));
    const preemptWritable = hmbirdTuningReady("preempt", binary);
    byId("hmbird-preempt").disabled = pending || !preemptWritable;
    setButton("hmbird-preempt-apply", null, preemptWritable);
    const yieldWritable = hmbirdTuningReady("yield", value => hmbirdYieldPattern.test(value));
    for (const id of ["hmbird-yield-enable", "hmbird-yield-fps", "hmbird-yield-room"]) {
        byId(id).disabled = pending || !yieldWritable;
    }
    setButton("hmbird-yield-apply", null, yieldWritable);
    const misfitWritable = hmbirdTuningReady("misfit", validMisfit);
    byId("hmbird-misfit").disabled = pending || !misfitWritable;
    setButton("hmbird-misfit-apply", null, misfitWritable);
    setButton("read-log", null, Boolean(status.kernel));
    setButton("export-diagnostics", null, Boolean(status.kernel));
    setButton("refresh", null, true);
    byId("refresh").classList.toggle("is-loading", pending);
    byId("refresh").setAttribute("aria-busy", String(pending));
}

function renderBoreFields() {
    const template = byId("bore-field-template");
    const list = byId("bore-tuning");
    for (const field of boreTuning) {
        const {key, id, label, max, unit} = field;
        const group = template.content.cloneNode(true);
        const input = group.querySelector("input");
        input.id = id;
        input.setAttribute("aria-describedby", `${id}-current ${id}-validation`);
        const range = key === "bore_cache_lifetime" ? `0–${max}${unit}，内核初始值 60000000 ns` : `0–${max}`;
        group.querySelector(".field-title").textContent = label;
        group.querySelector(".field-range").textContent = range;
        group.querySelector(".field-current").id = `${id}-current`;
        const validation = group.querySelector(".field-validation");
        validation.id = `${id}-validation`;
        validation.textContent = `请输入 0 至 ${max} 的整数，无前导零。`;
        const button = group.querySelector("button");
        button.id = `${id}-apply`;
        button.setAttribute("aria-label", `应用并保存${label}`);
        button.onclick = () => {
            const value = input.value;
            if (button.disabled || !validDecimal(value, max)) return;
            return act(() => boreParameterReady(field) ? `set ${key.toUpperCase()} ${value}` : "", {
                reset: id,
                readback: () => runtimeReadback(key, current => validDecimal(current, max), unit)
            });
        };
        list.append(group);
        trackDraft(id);
    }
}

renderBoreFields();
trackDraft("qdisc");
trackDraft("ttl");
for (const name of schedulers) {
    const button = document.createElement("button");
    button.textContent = name;
    button.dataset.scheduler = name;
    button.hidden = true;
    button.onclick = () => act(`set SCHED ${name}`);
    byId("sched-buttons").append(button);
}
const tabs = document.querySelectorAll("nav button");
for (const tab of tabs) {
    tab.onclick = () => {
        if (tab.getAttribute("aria-current") === "page") return;
        for (const button of tabs) {
            const selected = button === tab;
            if (selected) button.setAttribute("aria-current", "page");
            else button.removeAttribute("aria-current");
            byId(button.dataset.page).hidden = !selected;
        }
        window.scrollTo(0, 0);
        renderLiveChip();
        if (tab.dataset.page === "onyx" && typeof readOnyx === "function") {
            perform(readOnyx);
            return;
        }
        if (tab.dataset.page === "features") renderCapabilities();
        if (tab.dataset.page === "features" && config === null && !pending) {
            perform(async () => {
                if (status.kernel) await updateLive();
                await readCapabilities();
            });
        } else if (livePageVisible()) {
            pollLive();
        }
        scheduleLive();
    };
}
updateThemeButton();
byId("theme-toggle").onclick = () => setTheme(themeName() === "dark" ? "light" : "dark");
byId("bore-btn").onclick = () => {
    const target = live.bore === "1" ? 0 : 1;
    return act(() => boreReady() ? `bore ${target}` : "");
};
byId("bbr-btn").onclick = () => {
    const target = bbrTarget();
    return act(() => bbrReady(target) ? `set BBR3 ${target}` : "");
};
byId("opt").onclick = () => {
    const preset = byId("ahead").value;
    if (["128", "256", "512"].includes(preset)) act(`set OPT ${preset}`);
};
byId("qdisc-btn").onclick = () => {
    const name = byId("qdisc").value;
    if (byId("qdisc-btn").disabled || !qdiscChoices.includes(name)) return;
    return act(() => qdiscReady() ? `set QDISC ${name}` : "", {
        reset: "qdisc",
        readback: () => runtimeReadback("qdisc", Boolean)
    });
};
byId("ttl-btn").onclick = () => {
    const value = byId("ttl").value;
    if (byId("ttl-btn").disabled || !validDecimal(value, 60000)) return;
    const enableMglru = live.mglru === "0" && value !== "0";
    return act(() => ttlCanApply(value, enableMglru) ? `set ${enableMglru ? "MGLRU_TTL" : "TTL"} ${value}` : "", {
        reset: "ttl",
        readback: () => runtimeReadback("ttl", decimal, " ms")
    });
};
byId("mglru-btn").onclick = () => {
    if (byId("mglru-btn").disabled) return;
    const target = live.mglru === "1" ? 0 : 1;
    return act(() => mglruReady() ? `set MGLRU ${target}` : "");
};
byId("hmbird-main-toggle").onclick = () => {
    const enabled = live.hmbird === "1";
    return act(() => enabled ? (hmbirdSwitchReady(true) ? "hmbird off" : "") :
        (hmbirdSwitchReady(false) ? "hmbird on" : ""));
};
byId("hmbird-on").onclick = () => act(() => hmbirdSwitchReady(false) ? "hmbird on" : "");
byId("hmbird-off").onclick = () => act(() => hmbirdSwitchReady(true) ? "hmbird off" : "");
byId("hmbird-preempt-apply").onclick = () => {
    const value = byId("hmbird-preempt").value;
    if (binary(value)) return act(() => hmbirdTuningReady("preempt", binary) ? `hmbird preempt ${value}` : "");
};
byId("hmbird-yield-apply").onclick = () => {
    const enabled = byId("hmbird-yield-enable").value;
    const fps = byId("hmbird-yield-fps").value;
    const room = byId("hmbird-yield-room").value;
    const micros = Number(room);
    if (!binary(enabled) || !["30", "60", "90", "120"].includes(fps) ||
        !/^\d{1,3}$/.test(room) || micros < 5 || micros > 100 || micros % 5 !== 0) {
        notify("请选择算法帧率，余量填 5 至 100 µs 的 5 倍数。", true);
        return;
    }
    return act(() => hmbirdTuningReady("yield", current => hmbirdYieldPattern.test(current)) ? `hmbird yield ${enabled} ${fps} ${micros / 5}` : "");
};
byId("hmbird-misfit-apply").onclick = () => {
    if (byId("hmbird-misfit-apply").disabled) return;
    const value = byId("hmbird-misfit").value;
    if (!validMisfit(value)) {
        notify("请输入 1 至 1024 的整数，首位须为 1 至 9。", true);
        return;
    }
    return act(() => hmbirdTuningReady("misfit", validMisfit) ? `hmbird misfit ${value}` : "");
};
byId("read-log").onclick = () => perform(async () => {
    byId("output").textContent = await run("log") || "暂无日志";
});
byId("export-diagnostics").onclick = () => perform(async () => {
    const path = parse(await run("diagnostics")).report_path;
    if (!path) throw new Error("未收到诊断报告路径。");
    byId("output").textContent = `报告已保存到 ${path}`;
    notify("诊断报告已保存。");
});
byId("refresh").onclick = () => perform(async () => {
    drafts.clear();
    await readStatus();
    if (!byId("onyx").hidden && typeof readOnyx === "function") await readOnyx();
    if (!byId("features").hidden) await readCapabilities();
    notify("已刷新状态");
});
byId("ttl-validation").textContent = "请输入 0 至 60000 毫秒的整数，无前导零。";
perform(readStatus);


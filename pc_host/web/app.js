(() => {
  "use strict";

  const BUTTON_BITS = [
    { bit: 0, name: "A" },
    { bit: 1, name: "B" },
    { bit: 2, name: "X" },
    { bit: 3, name: "Y" },
    { bit: 4, name: "LB" },
    { bit: 5, name: "RB" },
    { bit: 6, name: "Back" },
    { bit: 7, name: "Start" },
    { bit: 8, name: "L3" },
    { bit: 9, name: "R3" },
    { bit: 10, name: "DUp" },
    { bit: 11, name: "DDown" },
    { bit: 12, name: "DLeft" },
    { bit: 13, name: "DRight" },
    { bit: 14, name: "Guide" },
  ];

  // Exact parity with pc_host/pocketpad/backends/kbm_backend.py VK_CODES & _MOUSE_FLAGS
  const VALID_KEYS = new Set([
    ..."ABCDEFGHIJKLMNOPQRSTUVWXYZ".split(""),
    ..."0123456789".split(""),
    "BACKSPACE", "TAB", "ENTER", "RETURN", "SHIFT", "CTRL", "ALT", "CAPSLOCK",
    "ESC", "ESCAPE", "SPACE", "PAGEUP", "PAGEDOWN", "END", "HOME",
    "LEFT", "UP", "RIGHT", "DOWN", "SNAPSHOT", "INSERT", "DELETE",
    "LWIN", "RWIN",
    "F1", "F2", "F3", "F4", "F5", "F6", "F7", "F8", "F9", "F10", "F11", "F12",
    "NUMLOCK", "LSHIFT", "RSHIFT", "LCTRL", "RCTRL", "LALT", "RALT",
    "SEMICOLON", "EQUALS", "COMMA", "MINUS", "PERIOD", "SLASH", "GRAVE",
    "LBRACKET", "BACKSLASH", "RBRACKET", "APOSTROPHE",
    "PAUSE", "PRINT", "SCROLLLOCK", "APPS",
    "NUMPAD0", "NUMPAD1", "NUMPAD2", "NUMPAD3", "NUMPAD4",
    "NUMPAD5", "NUMPAD6", "NUMPAD7", "NUMPAD8", "NUMPAD9",
    "MULTIPLY", "ADD", "SUBTRACT", "DECIMAL", "DIVIDE",
  ]);
  const MOUSE_BUTTONS = ["left", "right", "middle"];
  const DIRECTIONAL_STICK_TYPES = new Set(["wasd", "arrows", "keys"]);
  const PROFILE_NAME_RE = /^[A-Za-z0-9_-]{1,64}$/;
  const STICK_MAX_OFFSET = 18;

  const state = {
    status: null,
    profiles: [],
    activeProfile: "xbox_default",
    editingProfileName: null,
    ws: null,
    hasConnectedOnce: false,
    lastWsEventAt: 0,
    reconnectDelayMs: 1000,
    reconnectTimer: null,
  };

  // Cached DOM references
  const dom = {};

  function $(id) {
    return document.getElementById(id);
  }

  function nowMs() {
    return typeof performance !== "undefined" ? performance.now() : Date.now();
  }

  function cacheDom() {
    dom.versionBadge = $("host-version-badge");
    dom.wsStatusDot = $("ws-status-dot");
    dom.wsStatusText = $("ws-status-text");
    dom.phoneStatusDot = $("phone-status-dot");
    dom.phoneStatusText = $("phone-status-text");
    dom.rttValue = $("rtt-value");
    dom.activeProfileBadge = $("active-profile-badge");

    dom.qrImage = $("qr-image");
    dom.refreshQrBtn = $("refresh-qr-btn");
    dom.lanIpValue = $("lan-ip-value");
    dom.tokenValue = $("token-value");
    dom.udpPortsValue = $("udp-ports-value");
    dom.wsPortValue = $("ws-port-value");
    dom.pairingUriValue = $("pairing-uri-value");
    dom.manualConnectHint = $("manual-connect-hint");

    dom.vigemBadge = $("vigem-badge");
    dom.vigemMissingBox = $("vigem-missing-box");
    dom.telPhoneStatus = $("tel-phone-status");
    dom.telPhoneName = $("tel-phone-name");
    dom.telRtt = $("tel-rtt");
    dom.telClients = $("tel-clients");

    dom.visSeq = $("vis-seq");
    dom.visResetBadge = $("vis-reset-badge");
    dom.visStreamBadge = $("vis-stream-badge");
    dom.ltVal = $("lt-val");
    dom.rtVal = $("rt-val");
    dom.ltBar = $("lt-bar");
    dom.rtBar = $("rt-bar");
    dom.svgLtFill = $("svg-lt-fill");
    dom.svgRtFill = $("svg-rt-fill");
    dom.stickLeftGroup = $("stick-left-group");
    dom.stickRightGroup = $("stick-right-group");
    dom.stickLeftCap = $("stick-left-cap");
    dom.stickRightCap = $("stick-right-cap");
    dom.readoutLx = $("readout-lx");
    dom.readoutLy = $("readout-ly");
    dom.readoutRx = $("readout-rx");
    dom.readoutRy = $("readout-ry");
    dom.readoutButtons = $("readout-buttons");

    dom.profileSwitcher = $("profile-switcher");
    dom.newCustomBtn = $("new-custom-btn");
    dom.editorForm = $("profile-editor-form");
    dom.editName = $("edit-name");
    dom.editDisplayName = $("edit-display-name");
    dom.editMode = $("edit-mode");
    dom.editDeadzone = $("edit-deadzone");
    dom.valDeadzone = $("val-deadzone");
    dom.editSensitivity = $("edit-sensitivity");
    dom.valSensitivity = $("val-sensitivity");
    dom.editCurve = $("edit-curve");
    dom.valCurve = $("val-curve");
    dom.xboxModeNote = $("xbox-mode-note");
    dom.kbmEditorSections = $("kbm-editor-sections");

    dom.lsType = $("ls-type");
    dom.lsKeysGrid = $("ls-keys-grid");
    dom.lsUp = $("ls-up");
    dom.lsDown = $("ls-down");
    dom.lsLeft = $("ls-left");
    dom.lsRight = $("ls-right");

    dom.rsType = $("rs-type");
    dom.rsKeysGrid = $("rs-keys-grid");
    dom.rsUp = $("rs-up");
    dom.rsDown = $("rs-down");
    dom.rsLeft = $("rs-left");
    dom.rsRight = $("rs-right");

    dom.triggersConfig = $("triggers-config");
    dom.buttonsConfig = $("buttons-config");
    dom.saveFeedback = $("save-feedback");
    dom.saveActivateBtn = $("save-activate-btn");
  }

  // --- API Helpers ---
  async function apiGet(url) {
    const res = await fetch(url, { cache: "no-store" });
    if (!res.ok) {
      throw new Error(`GET ${url} failed (${res.status})`);
    }
    return res.json();
  }

  async function apiPost(url, payload) {
    const res = await fetch(url, {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify(payload),
    });
    const data = await res.json().catch(() => ({}));
    if (!res.ok) {
      throw new Error(data.error || `POST ${url} failed (${res.status})`);
    }
    return data;
  }

  // --- Status & Pairing Rendering ---
  function formatRtt(rtt) {
    if (rtt === null || rtt === undefined || Number.isNaN(Number(rtt))) {
      return "-- ms";
    }
    return `${Number(rtt).toFixed(1)} ms`;
  }

  function applyStatus(s, { fromHttp = false, reqAt = 0 } = {}) {
    if (!s || typeof s !== "object") return;

    // Ignore stale HTTP status fields if a newer WebSocket event arrived while fetch was in flight.
    const staleVolatile = fromHttp && state.lastWsEventAt > reqAt;

    const merged = { ...(state.status || {}) };
    for (const [k, v] of Object.entries(s)) {
      if (
        staleVolatile &&
        (k === "phone_connected" ||
          k === "phone_name" ||
          k === "connected_clients" ||
          k === "rtt_ms" ||
          k === "active_profile")
      ) {
        continue;
      }
      merged[k] = v;
    }
    state.status = merged;

    if (s.version !== undefined) {
      dom.versionBadge.textContent = `v${s.version}`;
    }

    if (s.lan_ip !== undefined) {
      dom.lanIpValue.textContent = s.lan_ip;
      const udpPort = s.udp_port ?? state.status.udp_port ?? 55551;
      const wsPort = s.ws_port ?? state.status.ws_port ?? 55552;
      const discPort = s.discovery_port ?? state.status.discovery_port ?? 55550;
      const token = s.token ?? state.status.token ?? "";

      dom.udpPortsValue.textContent = `${udpPort} / ${discPort}`;
      dom.wsPortValue.textContent = String(wsPort);
      dom.tokenValue.textContent = token;
      dom.pairingUriValue.textContent = `pocketpad://${s.lan_ip}:${udpPort}:${wsPort}:${token}`;
      dom.manualConnectHint.textContent = `${s.lan_ip}:${udpPort}`;
    }

    if (s.vigembus_available !== undefined) {
      const ok = Boolean(s.vigembus_available);
      dom.vigemBadge.textContent = ok ? "ViGEmBus Installed" : "ViGEmBus Missing";
      dom.vigemBadge.className = `badge ${ok ? "badge-ok" : "badge-warn"}`;
      dom.vigemMissingBox.classList.toggle("hidden", ok);
    }

    if (!staleVolatile && s.phone_connected !== undefined) {
      const connected = Boolean(s.phone_connected);
      const label = connected ? (s.phone_name || "Phone Connected") : "No Phone Connected";
      dom.phoneStatusDot.className = `dot ${connected ? "dot-ok" : "dot-muted"}`;
      dom.phoneStatusText.textContent = label;
      dom.telPhoneStatus.textContent = connected ? "Connected" : "Waiting";
      dom.telPhoneStatus.style.color = connected ? "#34d399" : "#94a3b8";
      dom.telPhoneName.textContent = connected ? (s.phone_name || "Android Device") : "—";
    }

    if (!staleVolatile && s.connected_clients !== undefined) {
      dom.telClients.textContent = String(s.connected_clients);
    }

    if (!staleVolatile && s.rtt_ms !== undefined) {
      const rttText = formatRtt(s.rtt_ms);
      dom.rttValue.textContent = rttText;
      dom.telRtt.textContent = rttText;
    }

    if (!staleVolatile && s.active_profile !== undefined) {
      state.activeProfile = s.active_profile;
      dom.activeProfileBadge.textContent = s.active_profile;
      renderProfileTabs();
    }
  }

  async function refreshStatusAndQr() {
    const reqAt = nowMs();
    try {
      const status = await apiGet("/api/status");
      applyStatus(status, { fromHttp: true, reqAt });
      dom.qrImage.src = `/api/qr.svg?t=${Date.now()}`;
    } catch (err) {
      console.error("Failed to refresh status:", err);
    }
  }

  // --- Controller Visualizer ---
  function clamp(val, min, max) {
    return Math.max(min, Math.min(max, val));
  }

  function clampStickOffset(dx, dy, maxRadius) {
    const mag = Math.hypot(dx, dy);
    if (mag <= maxRadius || mag === 0) {
      return [dx, dy];
    }
    const scale = maxRadius / mag;
    return [dx * scale, dy * scale];
  }

  function renderControllerState(msg) {
    const buttons = Number(msg.buttons || 0);
    const lx = clamp(Number(msg.lx || 0), -32768, 32767);
    const ly = clamp(Number(msg.ly || 0), -32768, 32767);
    const rx = clamp(Number(msg.rx || 0), -32768, 32767);
    const ry = clamp(Number(msg.ry || 0), -32768, 32767);
    const lt = clamp(Number(msg.lt || 0), 0, 255);
    const rt = clamp(Number(msg.rt || 0), 0, 255);
    const flags = Number(msg.flags || 0);

    dom.visSeq.textContent = String(msg.seq ?? 0);
    dom.visResetBadge.classList.toggle("hidden", (flags & 0x01) === 0);

    const isStreaming = Boolean(msg.connected);
    dom.visStreamBadge.textContent = isStreaming ? "Streaming" : "Idle";
    dom.visStreamBadge.className = `badge ${isStreaming ? "badge-ok" : "badge-muted"}`;

    if (msg.rtt_ms !== undefined) {
      const rttText = formatRtt(msg.rtt_ms);
      dom.rttValue.textContent = rttText;
      dom.telRtt.textContent = rttText;
    }

    if (msg.active_profile && msg.active_profile !== state.activeProfile) {
      state.activeProfile = msg.active_profile;
      dom.activeProfileBadge.textContent = msg.active_profile;
      renderProfileTabs();
    }

    // Triggers
    const ltPct = (lt / 255) * 100;
    const rtPct = (rt / 255) * 100;
    dom.ltVal.textContent = String(lt);
    dom.rtVal.textContent = String(rt);
    dom.ltBar.style.width = `${ltPct.toFixed(1)}%`;
    dom.rtBar.style.width = `${rtPct.toFixed(1)}%`;
    dom.svgLtFill.setAttribute("opacity", (lt / 255).toFixed(2));
    dom.svgRtFill.setAttribute("opacity", (rt / 255).toFixed(2));

    // Analog Sticks (PROTOCOL.md: Y up is positive; SVG Y down is positive).
    // Clamp visually to STICK_MAX_OFFSET radius so un-clamped square diagonals stay inside the well.
    const [ldx, ldy] = clampStickOffset(
      (lx / 32768) * STICK_MAX_OFFSET,
      -(ly / 32768) * STICK_MAX_OFFSET,
      STICK_MAX_OFFSET
    );
    const [rdx, rdy] = clampStickOffset(
      (rx / 32768) * STICK_MAX_OFFSET,
      -(ry / 32768) * STICK_MAX_OFFSET,
      STICK_MAX_OFFSET
    );

    dom.stickLeftCap.setAttribute("transform", `translate(${ldx.toFixed(2)}, ${ldy.toFixed(2)})`);
    dom.stickRightCap.setAttribute("transform", `translate(${rdx.toFixed(2)}, ${rdy.toFixed(2)})`);

    dom.readoutLx.textContent = String(lx);
    dom.readoutLy.textContent = String(ly);
    dom.readoutRx.textContent = String(rx);
    dom.readoutRy.textContent = String(ry);

    // Stick clicks L3 / R3
    const l3Pressed = (buttons & (1 << 8)) !== 0;
    const r3Pressed = (buttons & (1 << 9)) !== 0;
    dom.stickLeftGroup.classList.toggle("stick-pressed", l3Pressed);
    dom.stickRightGroup.classList.toggle("stick-pressed", r3Pressed);

    // Buttons
    const pressedNames = [];
    for (const { bit, name } of BUTTON_BITS) {
      const pressed = (buttons & (1 << bit)) !== 0;
      if (pressed) {
        pressedNames.push(name);
      }
      const el = $(`btn-${name}`);
      if (el) {
        el.classList.toggle("active", pressed);
      }
    }
    dom.readoutButtons.textContent = pressedNames.length > 0 ? pressedNames.join(", ") : "None";
  }

  // --- WebSocket Connection ---
  function setWsStatus(statusKind, label) {
    dom.wsStatusDot.className = `dot ${statusKind}`;
    dom.wsStatusText.textContent = label;
  }

  function connectWebSocket() {
    if (state.reconnectTimer) {
      clearTimeout(state.reconnectTimer);
      state.reconnectTimer = null;
    }

    if (state.ws && state.ws.readyState < 2) {
      try {
        state.ws.close();
      } catch {
        // Ignore close errors on stale socket
      }
    }

    const proto = window.location.protocol === "https:" ? "wss:" : "ws:";
    const wsUrl = `${proto}//${window.location.host}/ws?role=dashboard`;
    setWsStatus("dot-warn", "Connecting...");

    let ws;
    try {
      ws = new WebSocket(wsUrl);
    } catch (err) {
      console.error("WebSocket creation failed:", err);
      scheduleReconnect();
      return;
    }

    state.ws = ws;

    ws.addEventListener("open", () => {
      if (state.ws !== ws) return;
      state.reconnectDelayMs = 1000;
      setWsStatus("dot-ok", "Dashboard Live");
      if (state.hasConnectedOnce) {
        refreshStatusAndQr();
        loadProfiles(false);
      }
      state.hasConnectedOnce = true;
    });

    ws.addEventListener("message", (event) => {
      if (state.ws !== ws) return;
      let msg;
      try {
        msg = JSON.parse(event.data);
      } catch (err) {
        console.warn("Invalid JSON from /ws:", err);
        return;
      }

      if (!msg || typeof msg !== "object") return;
      state.lastWsEventAt = nowMs();

      switch (msg.type) {
        case "auth_ok":
          applyStatus({
            active_profile: msg.active_profile,
            vigembus_available: msg.vigembus_available,
          });
          break;
        case "status":
          applyStatus(msg);
          break;
        case "state":
          renderControllerState(msg);
          break;
        case "profile_changed":
          if (msg.active_profile) {
            state.activeProfile = msg.active_profile;
            dom.activeProfileBadge.textContent = msg.active_profile;
          }
          if (msg.profile && msg.profile.name) {
            upsertLocalProfile(msg.profile);
          }
          renderProfileTabs();
          break;
        default:
          break;
      }
    });

    ws.addEventListener("close", () => {
      if (state.ws !== ws) return;
      setWsStatus("dot-danger", "Reconnecting...");
      scheduleReconnect();
    });

    ws.addEventListener("error", () => {
      if (state.ws !== ws) return;
      setWsStatus("dot-danger", "WS Error");
    });
  }

  function scheduleReconnect() {
    if (state.reconnectTimer) return;
    const delay = state.reconnectDelayMs;
    state.reconnectDelayMs = Math.min(state.reconnectDelayMs * 1.5, 5000);
    state.reconnectTimer = setTimeout(() => {
      state.reconnectTimer = null;
      connectWebSocket();
    }, delay);
  }

  // --- Profiles & Keybinding Editor ---
  function upsertLocalProfile(profile) {
    const idx = state.profiles.findIndex((p) => p.name === profile.name);
    if (idx >= 0) {
      state.profiles[idx] = profile;
    } else {
      state.profiles.push(profile);
    }
  }

  async function loadProfiles(selectIntoEditor = true) {
    const reqAt = nowMs();
    try {
      const data = await apiGet("/api/profiles");
      if (state.lastWsEventAt <= reqAt && data.active_profile) {
        state.activeProfile = data.active_profile;
        dom.activeProfileBadge.textContent = state.activeProfile;
      }
      state.profiles = Array.isArray(data.profiles) ? data.profiles : [];

      renderProfileTabs();
      if (selectIntoEditor) {
        const current =
          state.profiles.find((p) => p.name === state.editingProfileName) ||
          state.profiles.find((p) => p.name === state.activeProfile) ||
          state.profiles[0];
        if (current) {
          populateEditor(current);
        }
      }
    } catch (err) {
      console.error("Failed to load profiles:", err);
      setSaveFeedback(`Failed to load profiles: ${err.message}`, true);
    }
  }

  function renderProfileTabs() {
    dom.profileSwitcher.innerHTML = "";
    for (const profile of state.profiles) {
      const btn = document.createElement("button");
      btn.type = "button";
      const isActive = profile.name === state.activeProfile;
      const isEditing = profile.name === state.editingProfileName;
      btn.className = `profile-tab${isActive ? " active" : ""}${isEditing ? " editing" : ""}`;
      btn.setAttribute("role", "tab");
      btn.setAttribute("aria-selected", String(isActive));

      const label = document.createElement("span");
      label.textContent = profile.display_name || profile.name;

      const chip = document.createElement("span");
      chip.className = `mode-chip ${profile.mode === "xbox" ? "xbox" : "kbm"}`;
      chip.textContent = profile.mode === "xbox" ? "Xbox" : "KBM";

      btn.appendChild(label);
      btn.appendChild(chip);

      btn.addEventListener("click", () => {
        populateEditor(profile);
        selectProfile(profile.name);
      });

      dom.profileSwitcher.appendChild(btn);
    }
  }

  async function selectProfile(name) {
    try {
      const res = await apiPost("/api/profiles/select", { name });
      state.activeProfile = res.active_profile || name;
      dom.activeProfileBadge.textContent = state.activeProfile;
      if (res.profile) {
        upsertLocalProfile(res.profile);
      }
      renderProfileTabs();
      setSaveFeedback(`Active profile switched to "${state.activeProfile}"`, false);
    } catch (err) {
      console.error("Failed to select profile:", err);
      setSaveFeedback(`Switch failed: ${err.message}`, true);
    }
  }

  function makeSelectOption(value, text) {
    const opt = document.createElement("option");
    opt.value = value;
    opt.textContent = text;
    return opt;
  }

  function buildBindingEditorRows() {
    // Triggers (LT, RT) constructed via DOM APIs (no innerHTML templating)
    dom.triggersConfig.innerHTML = "";
    for (const trig of ["lt", "rt"]) {
      const row = document.createElement("div");
      row.className = "trigger-row";

      const label = document.createElement("span");
      label.className = "trigger-name";
      label.textContent = trig.toUpperCase();

      const typeEl = document.createElement("select");
      typeEl.id = `trig-${trig}-type`;
      typeEl.setAttribute("aria-label", `${trig.toUpperCase()} action type`);
      typeEl.appendChild(makeSelectOption("mouse", "Mouse Click"));
      typeEl.appendChild(makeSelectOption("key", "Keyboard Key"));
      typeEl.appendChild(makeSelectOption("none", "Unbound"));

      const targetEl = document.createElement("input");
      targetEl.type = "text";
      targetEl.id = `trig-${trig}-target`;
      targetEl.setAttribute("list", "key-options");
      targetEl.placeholder = "left / SPACE";
      targetEl.setAttribute("aria-label", `${trig.toUpperCase()} target`);

      const threshEl = document.createElement("input");
      threshEl.type = "number";
      threshEl.id = `trig-${trig}-threshold`;
      threshEl.min = "1";
      threshEl.max = "255";
      threshEl.value = "40";
      threshEl.title = "Activation threshold (1..255)";
      threshEl.setAttribute("aria-label", `${trig.toUpperCase()} threshold`);

      row.appendChild(label);
      row.appendChild(typeEl);
      row.appendChild(targetEl);
      row.appendChild(threshEl);
      dom.triggersConfig.appendChild(row);

      typeEl.addEventListener("change", () => syncTriggerRowMode(typeEl, targetEl));
    }

    // All 15 Gamepad Buttons
    dom.buttonsConfig.innerHTML = "";
    for (const { name } of BUTTON_BITS) {
      const row = document.createElement("div");
      row.className = "binding-row";

      const label = document.createElement("span");
      label.className = "binding-btn-name";
      label.textContent = name;

      const typeEl = document.createElement("select");
      typeEl.id = `map-${name}-type`;
      typeEl.setAttribute("aria-label", `${name} mapping type`);
      typeEl.appendChild(makeSelectOption("none", "None"));
      typeEl.appendChild(makeSelectOption("key", "Key"));
      typeEl.appendChild(makeSelectOption("mouse", "Mouse"));

      const targetEl = document.createElement("input");
      targetEl.type = "text";
      targetEl.id = `map-${name}-target`;
      targetEl.setAttribute("list", "key-options");
      targetEl.placeholder = "Unbound";
      targetEl.setAttribute("aria-label", `${name} mapping target`);

      row.appendChild(label);
      row.appendChild(typeEl);
      row.appendChild(targetEl);
      dom.buttonsConfig.appendChild(row);

      typeEl.addEventListener("change", () => syncButtonRowMode(typeEl, targetEl));
    }
  }

  function syncTriggerRowMode(typeEl, targetEl) {
    const mode = typeEl.value;
    if (mode === "none") {
      targetEl.disabled = true;
      targetEl.removeAttribute("list");
      targetEl.placeholder = "Unbound";
    } else if (mode === "mouse") {
      targetEl.disabled = false;
      targetEl.setAttribute("list", "mouse-options");
      targetEl.placeholder = "left / right / middle";
      if (!MOUSE_BUTTONS.includes(targetEl.value.toLowerCase())) {
        targetEl.value = "left";
      }
    } else {
      targetEl.disabled = false;
      targetEl.setAttribute("list", "key-options");
      targetEl.placeholder = "Key (e.g. SPACE)";
    }
  }

  function syncButtonRowMode(typeEl, targetEl) {
    const mode = typeEl.value;
    if (mode === "none") {
      targetEl.disabled = true;
      targetEl.removeAttribute("list");
      targetEl.value = "";
      targetEl.placeholder = "Unbound";
    } else if (mode === "mouse") {
      targetEl.disabled = false;
      targetEl.setAttribute("list", "mouse-options");
      targetEl.placeholder = "left / right / middle";
      if (!MOUSE_BUTTONS.includes(targetEl.value.toLowerCase())) {
        targetEl.value = "left";
      }
    } else {
      targetEl.disabled = false;
      targetEl.setAttribute("list", "key-options");
      targetEl.placeholder = "Key (e.g. E)";
    }
  }

  function syncEditorModeVisibility() {
    const isXbox = dom.editMode.value === "xbox";
    dom.xboxModeNote.classList.toggle("hidden", !isXbox);
    dom.kbmEditorSections.classList.toggle("hidden", isXbox);
    dom.lsKeysGrid.classList.toggle("hidden", !DIRECTIONAL_STICK_TYPES.has(dom.lsType.value));
    dom.rsKeysGrid.classList.toggle("hidden", !DIRECTIONAL_STICK_TYPES.has(dom.rsType.value));
  }

  function populateEditor(profile) {
    state.editingProfileName = profile.name;
    dom.editName.value = profile.name || "custom";
    dom.editDisplayName.value = profile.display_name || profile.name || "Custom";
    dom.editMode.value = profile.mode === "xbox" ? "xbox" : "kbm";

    const dz = clamp(Number(profile.deadzone ?? 0.12), 0, 0.5);
    const sens = clamp(Number(profile.mouse_sensitivity ?? 15.0), 1, 60);
    const curve = clamp(Number(profile.mouse_curve ?? 1.2), 0.5, 3.0);
    dom.editDeadzone.value = String(dz);
    dom.valDeadzone.textContent = dz.toFixed(2);
    dom.editSensitivity.value = String(sens);
    dom.valSensitivity.textContent = sens.toFixed(1);
    dom.editCurve.value = String(curve);
    dom.valCurve.textContent = curve.toFixed(1);

    // Sticks
    const ls = profile.left_stick || {};
    const lsRawType = String(ls.type || "wasd").toLowerCase();
    const lsType = DIRECTIONAL_STICK_TYPES.has(lsRawType) || lsRawType === "mouse" || lsRawType === "none" ? lsRawType : "wasd";
    dom.lsType.value = lsType;
    dom.lsUp.value = ls.up || (lsType === "arrows" ? "UP" : "W");
    dom.lsDown.value = ls.down || (lsType === "arrows" ? "DOWN" : "S");
    dom.lsLeft.value = ls.left || (lsType === "arrows" ? "LEFT" : "A");
    dom.lsRight.value = ls.right || (lsType === "arrows" ? "RIGHT" : "D");

    const rs = profile.right_stick || {};
    const rsRawType = String(rs.type || "mouse").toLowerCase();
    const rsType = DIRECTIONAL_STICK_TYPES.has(rsRawType) || rsRawType === "mouse" || rsRawType === "none" ? rsRawType : "mouse";
    dom.rsType.value = rsType;
    dom.rsUp.value = rs.up || "UP";
    dom.rsDown.value = rs.down || "DOWN";
    dom.rsLeft.value = rs.left || "LEFT";
    dom.rsRight.value = rs.right || "RIGHT";

    // Triggers
    const triggers = profile.triggers || {};
    for (const trig of ["lt", "rt"]) {
      const cfg = triggers[trig] || { type: "none", threshold: 40 };
      const typeEl = $(`trig-${trig}-type`);
      const targetEl = $(`trig-${trig}-target`);
      const threshEl = $(`trig-${trig}-threshold`);

      const mappedType = cfg.type === "mouse" || cfg.type === "key" ? cfg.type : "none";
      typeEl.value = mappedType;
      targetEl.value = mappedType === "mouse" ? (cfg.button || "left") : (cfg.key || "");
      threshEl.value = String(clamp(Number(cfg.threshold ?? 40), 1, 255));
      syncTriggerRowMode(typeEl, targetEl);
    }

    // Buttons
    const buttons = profile.buttons || {};
    for (const { name } of BUTTON_BITS) {
      const cfg = buttons[name] || { type: "none" };
      const typeEl = $(`map-${name}-type`);
      const targetEl = $(`map-${name}-target`);

      const mappedType = cfg.type === "key" || cfg.type === "mouse" ? cfg.type : "none";
      typeEl.value = mappedType;
      targetEl.value = mappedType === "mouse" ? (cfg.button || "left") : (cfg.key || "");
      syncButtonRowMode(typeEl, targetEl);
    }

    syncEditorModeVisibility();
    renderProfileTabs();
  }

  function validateKeyName(rawKey, contextLabel) {
    const normalized = rawKey.trim().toUpperCase();
    if (!normalized) {
      throw new Error(`${contextLabel}: keyboard key cannot be empty.`);
    }
    if (!VALID_KEYS.has(normalized)) {
      throw new Error(`${contextLabel}: unsupported key "${rawKey.trim()}".`);
    }
    return normalized;
  }

  function validateMouseButton(rawBtn, contextLabel) {
    const normalized = rawBtn.trim().toLowerCase();
    if (!MOUSE_BUTTONS.includes(normalized)) {
      throw new Error(`${contextLabel}: mouse button must be left, right, or middle.`);
    }
    return normalized;
  }

  function readEditorProfile() {
    const name = dom.editName.value.trim();
    if (!PROFILE_NAME_RE.test(name)) {
      throw new Error("Profile ID must be 1–64 chars using only letters, numbers, '_' or '-'.");
    }
    const displayName = dom.editDisplayName.value.trim();
    if (!displayName) {
      throw new Error("Display Name cannot be empty.");
    }

    const mode = dom.editMode.value === "xbox" ? "xbox" : "kbm";

    const rawDz = Number(dom.editDeadzone.value);
    const rawSens = Number(dom.editSensitivity.value);
    const rawCurve = Number(dom.editCurve.value);
    if (!Number.isFinite(rawDz) || !Number.isFinite(rawSens) || !Number.isFinite(rawCurve)) {
      throw new Error("Deadzone, sensitivity, and curve must be valid numbers.");
    }

    const deadzone = clamp(rawDz, 0, 0.5);
    const mouseSensitivity = clamp(rawSens, 1, 60);
    const mouseCurve = clamp(rawCurve, 0.5, 3.0);

    if (mode === "xbox") {
      return {
        name,
        display_name: displayName,
        mode: "xbox",
        deadzone,
        mouse_sensitivity: mouseSensitivity,
        mouse_curve: mouseCurve,
        left_stick: { type: "xbox_left_stick" },
        right_stick: { type: "xbox_right_stick" },
        triggers: {
          lt: { type: "xbox_lt", threshold: 30 },
          rt: { type: "xbox_rt", threshold: 30 },
        },
        buttons: {},
      };
    }

    const buildStick = (prefix, stickLabel) => {
      const t = $(`${prefix}-type`).value;
      if (DIRECTIONAL_STICK_TYPES.has(t)) {
        return {
          type: t,
          up: validateKeyName($(`${prefix}-up`).value || (t === "arrows" ? "UP" : "W"), `${stickLabel} Up`),
          down: validateKeyName($(`${prefix}-down`).value || (t === "arrows" ? "DOWN" : "S"), `${stickLabel} Down`),
          left: validateKeyName($(`${prefix}-left`).value || (t === "arrows" ? "LEFT" : "A"), `${stickLabel} Left`),
          right: validateKeyName($(`${prefix}-right`).value || (t === "arrows" ? "RIGHT" : "D"), `${stickLabel} Right`),
        };
      }
      return { type: t };
    };

    const triggers = {};
    for (const trig of ["lt", "rt"]) {
      const t = $(`trig-${trig}-type`).value;
      const target = $(`trig-${trig}-target`).value;
      const rawThresh = parseInt($(`trig-${trig}-threshold`).value || "40", 10);
      if (!Number.isFinite(rawThresh)) {
        throw new Error(`${trig.toUpperCase()} threshold must be a number (1–255).`);
      }
      const threshold = clamp(rawThresh, 1, 255);
      if (t === "mouse") {
        triggers[trig] = {
          type: "mouse",
          button: validateMouseButton(target, trig.toUpperCase()),
          threshold,
        };
      } else if (t === "key") {
        triggers[trig] = {
          type: "key",
          key: validateKeyName(target, trig.toUpperCase()),
          threshold,
        };
      } else {
        triggers[trig] = { type: "none", threshold };
      }
    }

    const buttons = {};
    for (const { name: btnName } of BUTTON_BITS) {
      const t = $(`map-${btnName}-type`).value;
      const target = $(`map-${btnName}-target`).value;
      if (t === "mouse") {
        buttons[btnName] = {
          type: "mouse",
          button: validateMouseButton(target, `Button ${btnName}`),
        };
      } else if (t === "key") {
        buttons[btnName] = {
          type: "key",
          key: validateKeyName(target, `Button ${btnName}`),
        };
      } else {
        buttons[btnName] = { type: "none" };
      }
    }

    return {
      name,
      display_name: displayName,
      mode: "kbm",
      deadzone,
      mouse_sensitivity: mouseSensitivity,
      mouse_curve: mouseCurve,
      left_stick: buildStick("ls", "Left Stick"),
      right_stick: buildStick("rs", "Right Stick"),
      triggers,
      buttons,
    };
  }

  function setSaveFeedback(message, isError = false) {
    dom.saveFeedback.textContent = message;
    dom.saveFeedback.className = `save-feedback ${isError ? "err" : "ok"}`;
  }

  async function handleSaveProfile(alsoActivate) {
    let profile;
    try {
      profile = readEditorProfile();
    } catch (err) {
      setSaveFeedback(err.message, true);
      return;
    }

    try {
      const res = await apiPost("/api/profiles/save", profile);
      const saved = res.profile || profile;
      upsertLocalProfile(saved);
      state.editingProfileName = saved.name;

      if (alsoActivate) {
        await selectProfile(saved.name);
        setSaveFeedback(`Saved & activated "${saved.name}"`, false);
      } else {
        renderProfileTabs();
        setSaveFeedback(`Saved profile "${saved.name}"`, false);
      }
    } catch (err) {
      console.error("Failed to save profile:", err);
      setSaveFeedback(`Save failed: ${err.message}`, true);
    }
  }

  function createCustomTemplate() {
    const template = {
      name: "custom",
      display_name: "Custom KBM",
      mode: "kbm",
      deadzone: 0.14,
      mouse_sensitivity: 18.0,
      mouse_curve: 1.3,
      left_stick: { type: "wasd", up: "W", down: "S", left: "A", right: "D" },
      right_stick: { type: "mouse" },
      triggers: {
        lt: { type: "mouse", button: "right", threshold: 40 },
        rt: { type: "mouse", button: "left", threshold: 40 },
      },
      buttons: {
        A: { type: "key", key: "SPACE" },
        B: { type: "key", key: "C" },
        X: { type: "key", key: "R" },
        Y: { type: "key", key: "E" },
        LB: { type: "key", key: "Q" },
        RB: { type: "key", key: "F" },
        L3: { type: "key", key: "LSHIFT" },
        R3: { type: "key", key: "V" },
        Start: { type: "key", key: "ESC" },
        Back: { type: "key", key: "TAB" },
      },
    };
    populateEditor(template);
    setSaveFeedback("Editing new custom template — click Save Profile to persist.", false);
  }

  // --- Copy Buttons ---
  function wireCopyButtons() {
    document.querySelectorAll(".copy-btn").forEach((btn) => {
      btn.addEventListener("click", async () => {
        const targetId = btn.getAttribute("data-copy-target");
        const targetEl = $(targetId);
        if (!targetEl) return;
        const text = targetEl.textContent.trim();
        const prev = btn.textContent;
        try {
          await navigator.clipboard.writeText(text);
          btn.textContent = "Copied!";
        } catch {
          const ta = document.createElement("textarea");
          ta.value = text;
          ta.style.position = "fixed";
          ta.style.opacity = "0";
          document.body.appendChild(ta);
          ta.select();
          document.execCommand("copy");
          document.body.removeChild(ta);
          btn.textContent = "Copied!";
        }
        setTimeout(() => {
          btn.textContent = prev;
        }, 1400);
      });
    });
  }

  // --- Initialization ---
  function wireEvents() {
    dom.refreshQrBtn.addEventListener("click", refreshStatusAndQr);
    dom.newCustomBtn.addEventListener("click", createCustomTemplate);

    dom.editMode.addEventListener("change", syncEditorModeVisibility);
    dom.lsType.addEventListener("change", () => {
      if (dom.lsType.value === "arrows") {
        dom.lsUp.value = "UP";
        dom.lsDown.value = "DOWN";
        dom.lsLeft.value = "LEFT";
        dom.lsRight.value = "RIGHT";
      } else if (dom.lsType.value === "wasd") {
        dom.lsUp.value = "W";
        dom.lsDown.value = "S";
        dom.lsLeft.value = "A";
        dom.lsRight.value = "D";
      }
      syncEditorModeVisibility();
    });
    dom.rsType.addEventListener("change", syncEditorModeVisibility);

    dom.editDeadzone.addEventListener("input", () => {
      dom.valDeadzone.textContent = Number(dom.editDeadzone.value).toFixed(2);
    });
    dom.editSensitivity.addEventListener("input", () => {
      dom.valSensitivity.textContent = Number(dom.editSensitivity.value).toFixed(1);
    });
    dom.editCurve.addEventListener("input", () => {
      dom.valCurve.textContent = Number(dom.editCurve.value).toFixed(1);
    });

    dom.editorForm.addEventListener("submit", (e) => {
      e.preventDefault();
      handleSaveProfile(false);
    });

    dom.saveActivateBtn.addEventListener("click", () => {
      handleSaveProfile(true);
    });

    wireCopyButtons();
  }

  async function init() {
    cacheDom();
    buildBindingEditorRows();
    wireEvents();
    renderControllerState({ buttons: 0, lx: 0, ly: 0, rx: 0, ry: 0, lt: 0, rt: 0, flags: 0, connected: false });

    await Promise.all([refreshStatusAndQr(), loadProfiles(true)]);
    connectWebSocket();
  }

  document.addEventListener("DOMContentLoaded", init);
})();

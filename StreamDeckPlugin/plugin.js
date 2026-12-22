// Minimal Elgato Stream Deck+ plugin client for DuckSort & DuckDevelop.
// Reads the user's configured Stream Deck+ profile directly from:
//   DuckSort:    http://127.0.0.1:47123/{state,catalog,profile,command}
//   DuckDevelop: http://127.0.0.1:47124/{state,catalog,profile,command}

const PORTS = {
  ducksort: 47123,
  duckdevelop: 47124,
};

async function fetchProfile(app) {
  const port = PORTS[app] || PORTS.duckdevelop;
  const res = await fetch(`http://127.0.0.1:${port}/profile`);
  return res.json();
}

async function sendCommand(app, action, delta) {
  const port = PORTS[app] || PORTS.duckdevelop;
  const body = delta === undefined ? { action } : { action, delta };
  await fetch(`http://127.0.0.1:${port}/command`, {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify(body),
  });
}

async function handleEncoderEvent(app, slotIndex, eventType, ticks = 0) {
  const profile = await fetchProfile(app);
  const slot = profile.dials?.[slotIndex];
  if (!slot) return;

  if (eventType === "dialRotate") {
    const step = (ticks || 1) * (slot.sensitivity || 1.0);
    await sendCommand(app, slot.rotateActionID, step * 0.05);
  } else if (eventType === "dialDown") {
    await sendCommand(app, slot.pressActionID);
  } else if (eventType === "touchTap") {
    await sendCommand(app, slot.touchTapActionID);
  }
}

async function handleKeyPress(app, slotIndex) {
  const profile = await fetchProfile(app);
  const actionID = profile.keys?.[slotIndex];
  if (actionID && actionID !== "none") {
    await sendCommand(app, actionID);
  }
}

module.exports = { fetchProfile, sendCommand, handleEncoderEvent, handleKeyPress };

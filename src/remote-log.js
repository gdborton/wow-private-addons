const MARKER = "VENDORARB_STATE";

function parseStateLine(line) {
  if (!line) return null;
  const at = line.indexOf(MARKER);
  if (at < 0) return null;
  const json = line.slice(at + MARKER.length).trim();
  if (!json.startsWith("{")) return null;
  let data;
  try {
    data = JSON.parse(json);
  } catch {
    return null;
  }
  if (!data || typeof data.action !== "string") return null;
  return {
    action: data.action,
    detail: typeof data.detail === "string" ? data.detail : "",
    hint: typeof data.hint === "string" ? data.hint : "",
    urgent: data.urgent === true,
    crafting: data.crafting === true,
    jobs: typeof data.jobs === "string" ? data.jobs : "",
  };
}

module.exports = { MARKER, parseStateLine };

const params = new URLSearchParams(window.location.search);
const r1Enabled = import.meta.env.MODE !== "regression"
  && !(import.meta.env.DEV && params.get("diagnostics") === "1");

if (r1Enabled) void import("./r1-main.ts");
else void import("./legacy-main.ts");

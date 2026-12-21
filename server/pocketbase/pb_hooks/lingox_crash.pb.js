/// <reference path="../pb_data/types.d.ts" />
//
// LingoX crash-report intake: POST /api/lingox/crash
//
// Public create-only route (no public read/list: the crash_reports collection
// rules are null, so reports are only visible in the PocketBase dashboard).
// Reports are deduplicated by reportId so client retries are idempotent.
// Requires the app-embedded X-Lingox-Crash-Key header (level-1 abuse
// deterrent; the key is also in lib/core/crash/crash_reporter.dart).
routerAdd(
  "POST",
  "/api/lingox/crash",
  (e) => {
    // Keep the constant inside the handler: PocketBase's JSVM pool does not
    // expose file-level consts to handlers at request time.
    const crashReportKey = "494539e2991a9c79d72f84df644aa687";
    const provided = (e.request.header.get("X-Lingox-Crash-Key") || "").trim();
    if (!provided || provided !== crashReportKey) {
      throw new UnauthorizedError("Missing or invalid crash report key");
    }

    const str = (value, max) => {
      if (value === null || value === undefined) return "";
      let s = "" + value;
      if (s.length > max) s = s.substring(0, max);
      return s;
    };

    let body = {};
    try {
      const info = e.requestInfo();
      if (info && info.body) body = info.body;
    } catch (_) {
      throw new BadRequestError("Invalid JSON body");
    }

    const reportId = str(body.reportId, 80).trim();
    const installId = str(body.installId, 80).trim();
    const source = str(body.source, 40).trim();
    if (!reportId || !installId || !source) {
      throw new BadRequestError("Missing reportId, installId or source");
    }

    let existing = null;
    try {
      existing = e.app.findFirstRecordByData(
        "crash_reports",
        "report_id",
        reportId,
      );
    } catch (_) {
      existing = null;
    }
    if (existing) {
      return e.json(200, { ok: true, duplicate: true });
    }

    let crumbs = [];
    try {
      const raw = JSON.parse(JSON.stringify(body.breadcrumbs || []));
      if (Array.isArray(raw)) {
        for (const item of raw.slice(0, 50)) {
          if (!item || typeof item !== "object") continue;
          crumbs.push({
            t: str(item.t, 64),
            level: str(item.level, 16),
            category: str(item.category, 64),
            message: str(item.message, 500),
          });
        }
      }
    } catch (_) {
      crumbs = [];
    }

    const collection = e.app.findCollectionByNameOrId("crash_reports");
    const record = new Record(collection);
    record.set("report_id", reportId);
    record.set("install_id", installId);
    record.set("source", source);
    record.set("fatal", body.fatal === true);
    record.set("timestamp", str(body.timestamp, 64));
    record.set("app_version", str(body.appVersion, 40));
    record.set("build_number", str(body.buildNumber, 40));
    record.set("platform", str(body.platform, 40));
    record.set("os_version", str(body.osVersion, 300));
    record.set("locale", str(body.locale, 40));
    record.set("error", str(body.error, 10000));
    record.set("stack", str(body.stack, 40000));
    record.set("context", str(body.context, 10000));
    record.set("breadcrumbs", crumbs);
    e.app.save(record);

    return e.json(200, { ok: true });
  },
  $apis.bodyLimit(262144),
);

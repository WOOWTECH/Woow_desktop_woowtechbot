"""Decide pass or fail from what linux.sh / mac.sh left in OUTDIR, write OUTDIR/summary.json and print it.

Usage: python3 -I assert.py OUTDIR linux|mac
"""
import json
import pathlib
import sys

out = pathlib.Path(sys.argv[1])
platform = sys.argv[2]
VERSION = "woowtechbot 0.1.8"
CORE = "核心 OpenMausBot 0.1.219"
OUR_REPO = "https://github.com/WOOWTECH/Woow_desktop_woowtechbot"
UPSTREAM_REPO = "https://github.com/milind-soni/OpenMausBot"
checks, info = [], {}


def text(name):
    p = out / name
    return p.read_text(errors="replace").strip() if p.exists() else ""


def rc(name):
    t = text(f"{name}.rc")
    return int(t) if t.lstrip("-").isdigit() else None


def check(name, ok, detail=""):
    checks.append({"check": name, "pass": bool(ok), "detail": detail[:600]})


def report(d):
    p = out / d / "report.json"
    return json.loads(p.read_text()) if p.exists() else {}


def gui(d):
    r = report(d)
    screens = r.get("screens") or {}
    about = screens.get("about") or ""
    app_page = screens.get("appPage") or ""
    check(f"{d}: walked to About over DevTools", rc(f"{d}/drive") == 0, f"rc={rc(f'{d}/drive')} errors={r.get('errors')}")
    check(f"{d}: About shows '{VERSION}'", VERSION in about, about)
    check(f"{d}: About shows '{CORE}'", CORE in about, about)
    check(f"{d}: Settings > This app shows '{VERSION}'", VERSION in app_page, app_page[:300])
    links = {x.get("label"): x.get("href") for x in (r.get("aboutLinks") or [])}
    check(f"{d}: About's GitHub link opens {OUR_REPO}", links.get("GitHub") == OUR_REPO, json.dumps(links, ensure_ascii=False))
    check(f"{d}: About keeps an OpenMausBot link to {UPSTREAM_REPO}", links.get("OpenMausBot") == UPSTREAM_REPO, json.dumps(links, ensure_ascii=False))
    lic = [h for label, h in links.items() if label in ("授權", "License")]
    check(f"{d}: About's License link stays upstream's", bool(lic) and all(h.startswith(UPSTREAM_REPO) for h in lic), json.dumps(lic))
    brand = r.get("brand") or {}
    check(f"{d}: the bundled server's /api/brand names {OUR_REPO}", brand.get("repository") == OUR_REPO, json.dumps(brand))
    if platform == "linux":
        calls = text(f"{d}/xdg-open-calls.txt")
        check(f"{d}: clicking About's GitHub hands {OUR_REPO} to xdg-open", r.get("clickedGitHub") is True and calls.splitlines() == [OUR_REPO],
              f"clicked={r.get('clickedGitHub')} calls={calls!r}")
    tp = out / d / "tools.json"
    tools = json.loads(tp.read_text()) if tp.exists() else {}
    bots = tools.get("bots") or {}
    scoped = bots.get("allowed-both") or {}
    check(f"{d}: real tool list read from a model request (loopback model)", rc(f"{d}/tools") == 0 and bool(bots),
          f"rc={rc(f'{d}/tools')} errors={tools.get('errors')}")
    check(f"{d}: control tool document_read is listed when allowed", scoped.get("hasDocumentRead") is True, json.dumps(scoped)[:400])
    for label, b in bots.items():
        check(f"{d}: tool list has no generate_file ({label} bot)", b.get("requestsWithTools", 0) > 0 and b.get("hasGenerateFile") is False,
              json.dumps({k: b.get(k) for k in ("toolCount", "hasGenerateFile", "requestsWithTools")}))
    tool_info = {label: {k: b.get(k) for k in ("toolCount", "hasDocumentRead", "hasGenerateFile", "systemMentionsGenerateFile", "turnSucceeded")}
                 for label, b in bots.items()}
    snippets = [q.get("systemSnippets") for q in tools.get("requests", []) if q.get("systemSnippets")][:1]
    info[d] = {"about": about, "app_page_head": app_page[:300], "welcome_h1": (screens.get("welcome") or {}).get("h1"),
               "languages": (screens.get("welcome") or {}).get("languages"), "tool_list": tool_info,
               "system_prompt_generate_file_snippets": snippets, "prompt_preview": r.get("promptPreview"),
               "shots": [pathlib.Path(s).name for s in r.get("shots", [])], "page_url": r.get("pageUrl"),
               "waited_secs": r.get("waitedSecs"), "about_via": r.get("aboutVia"), "about_links": links, "brand": brand}


check("SHA256SUMS file verifies", rc("sha256-check") == 0, text("sha256-check.txt"))
check(f"hashes equal the ones pinned for {text('build-run.txt')}", rc("sha256-pinned") == 0 and bool(text("build-run.txt")), text("sha256-pinned.txt"))
if (out / "stable-copies.rc").exists():
    check("stable-named copies are byte-identical to the versioned files", rc("stable-copies") == 0, text("stable-copies.txt"))
check("fresh start looks up none of upstream's hosted services", rc("launch-network") == 0
      and "ok: a fresh" in text("launch-network.txt"), text("launch-network.txt")[-600:])
info["runner"] = text("runner.txt")
info["launch_network"] = text("launch-network.txt")[-1500:]

if platform == "linux":
    gui("appimage")
    di = text("dpkg-install.txt")
    check("deb installs (dpkg -i, apt-get -f only for dependencies) and its post-install setup is in place (check-deb-install.sh)",
          rc("dpkg-install") == 0 and "ok: the " in di, di[-600:])
    st = text("dpkg-status.txt")
    check("dpkg status of woowtechbot is 'ii' (install ok installed)", st.startswith("ii") and "install ok installed" in st, st)
    aa = text("aa-status.txt")
    check("browser AppArmor policy woowtechbot-browser is loaded", "ok: browser AppArmor policy loaded" in di
          and any(l.strip() == "woowtechbot-browser" for l in aa.splitlines()), aa)
    check("packaged headless browser runs as the normal user with its own sandbox (AppArmor profile attaches)",
          rc("browser-installed") == 0 and "sandbox-ok" in text("browser-installed.txt") and text("browser-installed-user.txt") != "root",
          f"user={text('browser-installed-user.txt')} rc={rc('browser-installed')} " + text("browser-installed.txt")[-300:])
    check("control: the same browser copied outside /opt is refused a sandbox", "sandbox-ok" not in text("browser-copy-outside-opt.txt"),
          text("browser-copy-outside-opt.txt")[-300:])
    gui("deb")
    handler = text("deb/xdg-mime.txt")
    check("deb: woowtechbot:// opens com.openmausbot.app.desktop (xdg-mime)", handler == "com.openmausbot.app.desktop", handler)
    info["opt_before"] = text("opt-before.txt")
    info["deb_installed"] = text("deb-installed.txt")
    info["dpkg_status"] = text("dpkg-status.txt")
    info["aa_status"] = text("aa-status.txt")
    info["browser_copy_outside_opt_tail"] = text("browser-copy-outside-opt.txt")[-300:]
    info["deb_sandbox_mode"] = text("deb/sandbox-mode.txt")
    info["appimage_xdg_mime"] = text("appimage/xdg-mime.txt")
    info["appimage_user_mimeapps"] = text("appimage/user-mimeapps.list")
    info["deb_xdg_settings"] = text("deb/xdg-settings.txt")
    info["deb_system_mimeinfo"] = text("deb/system-mimeinfo.txt")
    info["generate_file_host"] = text("generate-file-host.txt")
elif platform == "mac":
    for arch in ("arm64", "x64"):
        s = text(f"spctl-dmg-{arch}.txt")
        check(f"{arch} dmg: Gatekeeper accepts it (spctl -t open, primary signature)", rc(f"spctl-dmg-{arch}") == 0 and "accepted" in s, s)
        check(f"{arch} dmg: source=Notarized Developer ID", "source=Notarized Developer ID" in s, s)
        check(f"{arch} dmg: stapled ticket validates", rc(f"stapler-dmg-{arch}") == 0, text(f"stapler-dmg-{arch}.txt"))
        check(f"{arch} dmg: the app inside has its own stapled ticket", rc(f"stapler-dmgapp-{arch}") == 0, text(f"stapler-dmgapp-{arch}.txt"))
        s = text(f"spctl-dmgapp-{arch}.txt")
        check(f"{arch} dmg: Gatekeeper accepts the app inside (spctl -t execute)", rc(f"spctl-dmgapp-{arch}") == 0 and "accepted" in s, s)
        check(f"{arch} dmg: the app inside is source=Notarized Developer ID", "source=Notarized Developer ID" in s, s)
        sp = text(f"syspolicy-dmgapp-{arch}.txt")
        check(f"{arch} dmg: syspolicy_check distribution passes for the app inside (no Fatal)",
              rc(f"syspolicy-dmgapp-{arch}") == 0 and "Fatal" not in sp, sp)
    q = text("quarantine-app.txt")
    check("app kept the quarantine attribute for the assessment", "com.apple.quarantine" in q, q)
    s = text("spctl-app.txt")
    check("app: Gatekeeper accepts it with quarantine (spctl -a -vv)", rc("spctl-app") == 0 and "accepted" in s, s)
    check("app: source=Notarized Developer ID", "source=Notarized Developer ID" in s, s)
    check("app from the zip: stapled ticket validates", rc("stapler-zip-app") == 0, text("stapler-zip-app.txt"))
    check("app from the dmg: stapled ticket validates", rc("stapler-app") == 0, text("stapler-app.txt"))
    check("app: codesign --verify --deep --strict", rc("codesign-app") == 0, text("codesign-app.txt"))
    sp = text("syspolicy-check.txt")
    check("app copied from the dmg to /Applications: syspolicy_check distribution passes (no Fatal)",
          rc("syspolicy-check") == 0 and "Fatal" not in sp, sp)
    urls = text("url-types.txt")
    check("app: CFBundleURLSchemes has woowtechbot", rc("url-types") == 0 and '"woowtechbot"' in urls, urls)
    if text("mac/launch-mode.txt") == "quarantine-removed":
        for when in ("before-walk", "after-walk"):
            w = text(f"windows-{when}.txt")
            owners = [l.split("\t")[0] for l in w.splitlines() if l.strip()]
            check(f"no macOS downloaded-app prompt on screen {when.replace('-', ' ')} (screenshots not covered)",
                  rc(f"windows-{when}") == 0 and bool(owners) and "CoreServicesUIAgent" not in owners, w[-500:])
        info["prompt_dismiss"] = text("prompt-dismiss.txt")
    gui("mac")
    info["launch_mode"] = text("mac/launch-mode.txt")
    info["quarantined_first_open"] = {"drive_rc": rc("mac-quarantined-drive"), "errors": report("mac-quarantined").get("errors"),
                                      "quarantine_after_open": text("quarantine-after-open.txt")}
    info["first_open_prompt"] = {"open_state": text("open-quarantined-state.txt"), "prompt_process": text("prompt-process.txt")}
    info["spctl_app_execute"] = text("spctl-app-execute.txt")
    info["spctl_app_on_dmg"] = text("spctl-app-on-dmg.txt")
    info["syspolicy_check"] = text("syspolicy-check.txt")
    info["scheme_handler"] = text("scheme-handler.txt")
    info["info_plist"] = text("info-plist.txt")
    info["launch_arch"] = text("launch-arch.txt")
    check(f"launched the {text('launch-arch.txt')} app on a {text('runner.txt').splitlines()[-1] if text('runner.txt') else '?'} runner",
          text("launch-arch.txt") in ("arm64", "x64"), text("runner.txt"))
    info["codesign_dmg_arm64"] = text("codesign-dmg-arm64.txt")

summary = {"platform": platform, "pass": all(c["pass"] for c in checks), "checks": checks, "info": info}
(out / "summary.json").write_text(json.dumps(summary, ensure_ascii=False, indent=1))
print(json.dumps(summary, ensure_ascii=False, indent=1))
sys.exit(0 if summary["pass"] else 1)

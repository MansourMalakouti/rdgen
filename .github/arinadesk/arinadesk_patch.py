#!/usr/bin/env python3
"""ArinaDesk UI patch for the RustDesk Flutter client.

Target: RustDesk 1.5.3 - 1.5.5 (desktop_home_page.dart and main.dart).

Adds an "ArinaDesk tools" area to the left pane of the home page and, for
"incoming only" clients, a side panel that appears left of it (the window
widens): tickets with status, conversation and images, a box to write a
message, and the new-request form. Other clients keep a small dialog.
The area holds an announcement bar, the status of the newest ticket and two
buttons:
  1. "ticket and support request": opens the panel (newest ticket, or the
     new-request form when there is none).
  2. "quick system check": health card with native checks (dart:ffi /
     dart:io), no PowerShell or cmd involved.
A sound + window-to-front notification tells when an agent replies or closes
a ticket.

The "Ready" line of incoming-only clients becomes a status card, which also
shows when a technician is connected (reported by the connection manager).

It also bundles the Vazirmatn font (downloaded at build time, checksum
verified, SIL OFL licence) and registers it in flutter/pubspec.yaml.

The script FAILS (non-zero exit) if an anchor line is not found exactly once,
so a RustDesk upgrade that changes the UI breaks the build loudly instead of
silently producing a client without the buttons.

No company-specific values live here: this repository is public.
"""
import argparse
import hashlib
import pathlib
import re
import sys
import time
import urllib.request

HOME_PAGE = "flutter/lib/desktop/pages/desktop_home_page.dart"

MARKER = "buildArinaTools"

# extra Dart files shipped next to this script, copied into the RustDesk tree
EXTRA_DIR = "flutter/lib/arinadesk"
EXTRA_FILES = (
    "arina_access.dart",
    "arina_agent.dart",
    "arina_handover.dart",
    "arina_home.dart",
    "arina_id_card.dart",
    "arina_notes.dart",
    "arina_attach.dart",
    "arina_config.dart",
    "arina_notice.dart",
    "arina_status.dart",
    "arina_rating.dart",
    "arina_safemode.dart",
    "arina_ui_common.dart",
    "jalali.dart",
    "panel_controller.dart",
    "side_pane.dart",
    "support_api.dart",
    "support_store.dart",
    "support_ui.dart",
    "system_check_core.dart",
    "system_check_ui.dart",
    "ticket_store.dart",
    "ticket_submit.dart",
    "ticket_ui.dart",
    "ticket_watch.dart",
)

# Vazirmatn (SIL OFL 1.1), pinned release + SHA-256 so a changed file is rejected
PUBSPEC = "flutter/pubspec.yaml"
FONT_DIR = "flutter/assets/fonts"
FONT_URL = "https://raw.githubusercontent.com/rastikerdar/vazirmatn/v33.003/fonts/ttf/%s"
FONT_FILES = (
    ("Vazirmatn-Regular.ttf",
     "b69fd4c680b8f3f225feabcc655a2c585d97627b8f5f5c0f9985e894069f3a56"),
    ("Vazirmatn-Bold.ttf",
     "f635fdbea28f265de395ba83b4b1570dcf2f58d13c65469e61903b1c2d2ae723"),
)
FONT_YAML = (
    "    - family: Vazirmatn\n"
    "      fonts:\n"
    "        - asset: assets/fonts/Vazirmatn-Regular.ttf\n"
    "        - asset: assets/fonts/Vazirmatn-Bold.ttf\n"
    "          weight: 700\n"
)

# import line added to the home page (anchor must exist exactly once)
IMPORT_ANCHOR = "import 'package:flutter_hbb/consts.dart';"
IMPORT_INSERT_LINES = (
    "import 'package:flutter_hbb/arinadesk/arina_notice.dart';",
    "import 'package:flutter_hbb/arinadesk/arina_status.dart';",
    "import 'package:flutter_hbb/arinadesk/arina_ui_common.dart';",
    "import 'package:flutter_hbb/arinadesk/side_pane.dart';",
    "import 'package:flutter_hbb/arinadesk/support_ui.dart';",
    "import 'package:flutter_hbb/arinadesk/system_check_ui.dart';",
    "import 'package:flutter_hbb/arinadesk/arina_access.dart';",
    "import 'package:flutter_hbb/arinadesk/arina_agent.dart';",
    "import 'package:flutter_hbb/arinadesk/arina_handover.dart';",
    "import 'package:flutter_hbb/arinadesk/arina_home.dart';",
    "import 'package:flutter_hbb/arinadesk/arina_id_card.dart';",
)

# 1) the children list of buildLeftPane(): add our widget after the password board
LIST_ANCHOR = "if (!isOutgoingOnly) buildPasswordBoard(context),"
# customer tools for incoming-only builds, the agent card for technicians
LIST_INSERT = ("if (isIncomingOnly) buildArinaTools(context),\n"
               "      if (!isIncomingOnly) const ArinaAgentCard(),\n"
               "      if (!isIncomingOnly) const ArinaHandoverButton(),")

# 1b) build(): the side panel goes left of the home pane (incoming-only only)
PANE_ANCHOR = "buildLeftPane(context),"
PANE_INSERT = "if (isIncomingOnly) const ArinaSidePane(),"

# 2) the class body: add our methods right before buildRightPane()
METHOD_ANCHOR = "buildRightPane(BuildContext context) {"

# First line has no indent: the two spaces before METHOD_ANCHOR in the file are reused.
METHODS = r"""Widget buildArinaTools(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(left: 20, right: 16, top: 4, bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ArinaNoticeBar(onChanged: () => _updateWindowSize()),
          const ArinaTicketStatus(),
          ArinaToolButton(
              icon: Icons.support_agent,
              label: 'تیکت و درخواست پشتیبانی',
              primary: true,
              onPressed: () {
                final id = gFFI.serverModel.serverId.text.trim();
                if (bind.isIncomingOnly()) {
                  arinaOpenTrack(context, id);
                } else {
                  arinaOpenRequest(context, id);
                }
              }),
          const SizedBox(height: 8),
          ArinaToolButton(
              icon: Icons.speed,
              label: 'بررسی سریع سیستم',
              onPressed: () => showArinaSystemCheck(context)),
          ArinaAccessCard(onChanged: () => _updateWindowSize()),
        ],
      ),
    );
  }"""

# the status line under the home page becomes our status card
STATUS_ANCHOR = "OnlineStatusWidget("
STATUS_NEW = "ArinaStatusBar("

# the connection manager (main.dart) reports who is connected
MAIN_PAGE = "flutter/lib/main.dart"
MAIN_IMPORT_ANCHOR = "import 'consts.dart';"
MAIN_IMPORT = "import 'package:flutter_hbb/arinadesk/arina_status.dart';"
CM_ANCHOR = "await initEnv(kAppTypeConnectionManager);"
CM_INSERT = "arinaStartSessionReporter();"


def patch_main(root):
    path = root / MAIN_PAGE
    if not path.is_file():
        fail("file not found: %s" % path)
    with open(path, "r", encoding="utf-8", newline="") as f:
        src = f.read()
    if CM_INSERT in src:
        return
    nl = "\r\n" if "\r\n" in src else "\n"
    for anchor in (MAIN_IMPORT_ANCHOR, CM_ANCHOR):
        if src.count(anchor) != 1:
            fail("main.dart anchor found %d times: %s" % (src.count(anchor), anchor))
    src = src.replace(MAIN_IMPORT_ANCHOR, MAIN_IMPORT_ANCHOR + nl + MAIN_IMPORT, 1)
    src = src.replace(CM_ANCHOR, CM_ANCHOR + nl + "  " + CM_INSERT, 1)
    with open(path, "w", encoding="utf-8", newline="") as f:
        f.write(src)
    print("ArinaDesk patch applied to %s" % MAIN_PAGE)


CONNECTION = "src/server/connection.rs"

# the service itself checks the grant, so it ends on time whatever the UI does
GRANT_FN = """
// ArinaDesk: password of a time limited grant, "<until ms>|<password>".
fn arina_grant() -> Option<String> {
    let value = Config::get_option("arina-grant");
    let (until, password) = value.split_once('|')?;
    let left = until.parse::<i64>().ok()? - get_time();
    (left > 0 && left <= 8 * 3600 * 1000 + 60_000 && password.len() >= 8).then(|| password.to_owned())
}
"""

GRANT_CHECK = """        if let Some(password) = arina_grant() {
            if self.validate_password_plain(&password) {
                self.set_conn_audit_primary_auth(ConnAuditPrimaryAuth::TemporaryPassword);
                return true;
            }
        }
        // "click only" stays so for every other password
        if password::approve_mode() == ApproveMode::Click && !allow_permanent_password {
            return false;
        }
"""


def patch_connection(root):
    path = root / CONNECTION
    if not path.is_file():
        fail("file not found: %s" % path)
    with open(path, "r", encoding="utf-8", newline="") as f:
        src = f.read()
    if "fn arina_grant" in src:
        return
    nl = "\r\n" if "\r\n" in src else "\n"
    head = "fn validate_password(&mut self, allow_permanent_password: bool) -> bool {" + nl
    edits = [
        (head, head + GRANT_CHECK.replace("\n", nl)),
        ("ApproveMode::Click && !allow_logon_screen_password)",
         "ApproveMode::Click && !allow_logon_screen_password && arina_grant().is_none())"),
        ("password::approve_mode() == ApproveMode::Both && !password::has_valid_password()",
         "password::approve_mode() == ApproveMode::Both && !password::has_valid_password() && arina_grant().is_none()"),
    ]
    for anchor, new in edits:
        if src.count(anchor) != 1:
            fail("connection.rs anchor found %d times: %s" % (src.count(anchor), anchor))
        src = src.replace(anchor, new, 1)
    with open(path, "w", encoding="utf-8", newline="") as f:
        f.write(src + GRANT_FN.replace("\n", nl))
    print("ArinaDesk patch applied to %s" % CONNECTION)


def patch_home(root):
    """The customer home shows our ID card instead of tip, ID and password."""
    path = root / HOME_PAGE
    with open(path, "r", encoding="utf-8", newline="") as f:
        src = f.read()
    if "const ArinaIdCard()" in src:
        return
    edits = [
        (r'buildTip\(context\),',
         "if (!bind.isIncomingOnly()) buildTip(context),\n      "
         "if (bind.isIncomingOnly()) const ArinaIdCard(),"),
        (r'if \(!isOutgoingOnly\) buildIDBoard\(context\),',
         "if (!isOutgoingOnly && !bind.isIncomingOnly()) buildIDBoard(context),"),
        (r'if \(!isOutgoingOnly\) buildPasswordBoard\(context\),',
         "if (!isOutgoingOnly && !bind.isIncomingOnly()) buildPasswordBoard(context),"),
        # technicians see the customers first, the RustDesk page is a tab
        (r'child: ConnectionPage\(\),',
         "child: bind.isIncomingOnly()\n          ? ConnectionPage()\n"
         "          : ArinaTechHome(connectPage: ConnectionPage()),"),
        # technicians get the ID pane on the right, as Persian reads
        (r'children: \[(?=\s*if \(isIncomingOnly\) const ArinaSidePane\(\),)',
         "textDirection:\n          isIncomingOnly ? TextDirection.ltr : TextDirection.rtl,\n"
         "      children: ["),
        # no Quit button on the customer build
        (r'if \(bind\.isIncomingOnly\(\)\) \{(?=\s*final quitButtonText)', "if (false) {"),
    ]
    for pattern, new in edits:
        src, n = re.subn(pattern, lambda m: new, src)
        if n != 1:
            fail("home page pattern matched %d times: %s" % (n, pattern))
    with open(path, "w", encoding="utf-8", newline="") as f:
        f.write(src)
    print("ArinaDesk home applied to %s" % HOME_PAGE)


UPDATER = "src/updater.rs"


def patch_updater(root):
    """Customer builds install updates by themselves and look every hour."""
    path = root / UPDATER
    if not path.is_file():
        fail("file not found: %s" % path)
    with open(path, "r", encoding="utf-8", newline="") as f:
        src = f.read()
    if "fn arina_interval" in src:
        return
    edits = [
        ("if !(manually || config::Config::get_bool_option(keys::OPTION_ALLOW_AUTO_UPDATE)) {",
         "if !(manually || config::is_incoming_only() || config::Config::get_bool_option(keys::OPTION_ALLOW_AUTO_UPDATE)) {", 1),
        ("let mut check_interval = DUR_ONE_DAY;", "let mut check_interval = arina_interval();", 1),
        ("check_interval = DUR_ONE_DAY;", "check_interval = arina_interval();", 1),
    ]
    for anchor, new, count in edits:
        if src.count(anchor) != count:
            fail("updater.rs anchor found %d times: %s" % (src.count(anchor), anchor))
        src = src.replace(anchor, new)
    nl = "\r\n" if "\r\n" in src else "\n"
    src += nl.join([
        "",
        "// ArinaDesk: a published release reaches customers within about an hour.",
        "fn arina_interval() -> Duration {",
        "    if config::is_incoming_only() {",
        "        Duration::from_secs(60 * 60)",
        "    } else {",
        "        DUR_ONE_DAY",
        "    }",
        "}",
        "",
    ])
    with open(path, "w", encoding="utf-8", newline="") as f:
        f.write(src)
    print("ArinaDesk patch applied to %s" % UPDATER)


def add_inventory(here, dest):
    """Customer health reports also carry hardware and network details."""
    ui = dest / "system_check_ui.dart"
    src = ui.read_text(encoding="utf-8")
    anchor = "'checks': checks,"
    if src.count(anchor) != 1:
        fail("health report anchor found %d times" % src.count(anchor))
    ui.write_text(src.replace(anchor, "'checks': [...checks, ...await arinaInventory()],"),
                  encoding="utf-8")
    core = dest / "system_check_core.dart"
    core.write_text(core.read_text(encoding="utf-8")
                    + (here / "arina_inventory.dart").read_text(encoding="utf-8"),
                    encoding="utf-8")


TOOLBAR = "flutter/lib/common/widgets/toolbar.dart"


def patch_toolbar(root):
    """Technicians get a Safe Mode restart next to Ctrl+Alt+Del."""
    path = root / TOOLBAR
    if not path.is_file():
        fail("file not found: %s" % path)
    with open(path, "r", encoding="utf-8", newline="") as f:
        src = f.read()
    if "arinaAskSafeMode" in src:
        return
    nl = "\r\n" if "\r\n" in src else "\n"
    imported = "import 'package:flutter_hbb/consts.dart';"
    anchor = "  // insertLock"
    for a in (imported, anchor):
        if src.count(a) != 1:
            fail("toolbar.dart anchor found %d times: %s" % (src.count(a), a))
    entry = nl.join([
        "  if (isDefaultConn &&",
        "      !bind.isIncomingOnly() &&",
        "      ffiModel.keyboard &&",
        "      pi.platform == kPeerPlatformWindows) {",
        "    v.add(TTextMenu(",
        "        child: const Text('ری‌استارت در حالت امن',",
        "            style: TextStyle(fontFamily: 'Vazirmatn')),",
        "        onPressed: () => arinaAskSafeMode(id, ffi.dialogManager)));",
        "  }",
    ])
    src = src.replace(imported, imported + nl + "import 'package:flutter_hbb/arinadesk/arina_safemode.dart';", 1)
    src = src.replace(anchor, entry + nl + anchor, 1)
    with open(path, "w", encoding="utf-8", newline="") as f:
        f.write(src)
    print("ArinaDesk patch applied to %s" % TOOLBAR)


def fail(msg):
    print("ARINADESK PATCH ERROR: " + msg, file=sys.stderr)
    sys.exit(1)


def download_font(name, sha256, dest_dir):
    dest = dest_dir / name
    if dest.is_file() and hashlib.sha256(dest.read_bytes()).hexdigest() == sha256:
        return
    last = None
    for attempt in range(1, 4):
        try:
            with urllib.request.urlopen(FONT_URL % name, timeout=60) as r:
                data = r.read()
            got = hashlib.sha256(data).hexdigest()
            if got != sha256:
                fail("font checksum mismatch for %s (got %s)" % (name, got))
            dest.write_bytes(data)
            print("font ready: %s" % dest)
            return
        except SystemExit:
            raise
        except Exception as e:  # network hiccup: retry
            last = e
            time.sleep(3 * attempt)
    fail("could not download font %s: %s" % (name, last))


def install_fonts(root):
    dest_dir = root / FONT_DIR
    dest_dir.mkdir(parents=True, exist_ok=True)
    for name, sha in FONT_FILES:
        download_font(name, sha, dest_dir)

    pub = root / PUBSPEC
    if not pub.is_file():
        fail("file not found: %s" % pub)
    with open(pub, "r", encoding="utf-8", newline="") as f:
        text = f.read()
    if "family: Vazirmatn" in text:
        print("pubspec already lists Vazirmatn")
        return
    nl = "\r\n" if "\r\n" in text else "\n"
    anchor = nl + "  fonts:" + nl
    if text.count(anchor) != 1:
        fail("pubspec 'fonts:' anchor found %d times (expected 1)" % text.count(anchor))
    block = FONT_YAML.replace("\n", nl)
    text = text.replace(anchor, anchor + block, 1)
    with open(pub, "w", encoding="utf-8", newline="") as f:
        f.write(text)
    print("pubspec updated with Vazirmatn")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--rustdesk-root", default=".")
    args = ap.parse_args()

    root = pathlib.Path(args.rustdesk_root)
    path = root / HOME_PAGE
    if not path.is_file():
        fail("file not found: %s" % path)

    install_fonts(root)
    patch_main(root)
    patch_connection(root)
    patch_updater(root)
    patch_toolbar(root)

    # copy the extra Dart files (always, they are ours and safe to overwrite)
    here = pathlib.Path(__file__).resolve().parent
    dest = pathlib.Path(args.rustdesk_root) / EXTRA_DIR
    dest.mkdir(parents=True, exist_ok=True)
    for name in EXTRA_FILES:
        srcfile = here / name
        if not srcfile.is_file():
            fail("missing file next to the script: %s" % srcfile)
        (dest / name).write_bytes(srcfile.read_bytes())
        print("copied %s -> %s" % (name, dest))
    add_inventory(here, dest)

    # newline="" keeps the original line endings (LF or CRLF) untouched
    with open(path, "r", encoding="utf-8", newline="") as f:
        src = f.read()

    if MARKER in src:
        print("ArinaDesk patch already applied, nothing to do.")
        return

    nl = "\r\n" if "\r\n" in src else "\n"

    for name, anchor in (("import anchor", IMPORT_ANCHOR),
                         ("list anchor", LIST_ANCHOR),
                         ("pane anchor", PANE_ANCHOR),
                         ("status anchor", STATUS_ANCHOR),
                         ("method anchor", METHOD_ANCHOR)):
        n = src.count(anchor)
        if n != 1:
            fail("%s found %d times (expected exactly 1): %s" % (name, n, anchor))

    src = src.replace(IMPORT_ANCHOR, IMPORT_ANCHOR + nl + nl.join(IMPORT_INSERT_LINES), 1)
    src = src.replace(LIST_ANCHOR, LIST_ANCHOR + nl + "      " + LIST_INSERT, 1)
    src = src.replace(PANE_ANCHOR, PANE_INSERT + nl + "        " + PANE_ANCHOR, 1)
    src = src.replace(STATUS_ANCHOR, STATUS_NEW, 1)

    methods = METHODS.replace("\r\n", "\n").replace("\n", nl)
    src = src.replace(METHOD_ANCHOR, methods + nl + nl + "  " + METHOD_ANCHOR, 1)

    # sanity checks
    if src.count(MARKER) != 2:
        fail("unexpected marker count after patching: %d" % src.count(MARKER))
    if src.count("ArinaSidePane") != 1:
        fail("side panel was not inserted exactly once")
    if src.count("{") != src.count("}"):
        fail("brace count mismatch after patching")

    with open(path, "w", encoding="utf-8", newline="") as f:
        f.write(src)

    print("ArinaDesk patch applied to %s" % HOME_PAGE)
    # last: it rewrites a line the list insert anchors on
    patch_home(root)


if __name__ == "__main__":
    main()

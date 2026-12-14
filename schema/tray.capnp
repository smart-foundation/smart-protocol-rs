@0xa1b2c3d4e5f6010a;
# SPDX-License-Identifier: Busl-1.1

# ══════════════════════════════════════════════════════════════════════
# Tray — the system tray (A20, W1a).
#
# The tray types and verbs MOVE here from shell.capnp in the same commit
# that deletes ShellSession (A6), so T.TrayIconId keeps a referrer.
# Ordinal mapping (moved, not duplicated):
#   listTrayIcons          @0   was shell.capnp ShellSession @20
#   activateTrayIcon       @1   was shell.capnp ShellSession @21
#   listTrayIconsPaginated @2   was shell.capnp ShellSession @59
# W6 builds the smart-tray service and surface on this family.
# ══════════════════════════════════════════════════════════════════════

using T = import "types.capnp";

interface TrayService {
    listTrayIcons          @0 () -> (icons :List(TrayIcon));
    activateTrayIcon       @1 (id :T.TrayIconId) -> (result :T.VoidResult);
    listTrayIconsPaginated @2 (pagination :T.Pagination)
                           -> (icons :List(TrayIcon), total :UInt64);
}

struct TrayIcon {
    id      @0 :T.TrayIconId;
    title   @1 :Text;
    iconName @2 :Text;
    status  @3 :Text;
    tooltip @4 :Text;
    menu    @5 :List(TrayMenuItem);
    extensions @6 :T.StringMap; # open; backend-declared keys
}

struct TrayMenuItem {
    key      @0 :Text;
    label    @1 :Text;
    icon     @2 :Text;
    enabled  @3 :Bool;
    toggle   @4 :Bool;
    checked  @5 :Bool;
    children @6 :List(TrayMenuItem);
    extensions @7 :T.StringMap; # open; backend-declared keys
}

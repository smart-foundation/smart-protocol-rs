@0xa1b2c3d4e5f60031;
# SPDX-License-Identifier: Busl-1.1

# ══════════════════════════════════════════════════════════════════════
# Shell — the command interpreter and its gated door.
#
# WHAT THIS FILE CONTAINS NOW (post-A6, W1a):
#
#   ShellRoot (@0) — the acquisition door: `sensitive @0
#               (authority :Capability) -> (service :ShellService)`.
#               A NEW root interface with a gated accessor, deliberately
#               NOT ShellService promoted to first interface (see below).
#
#   ShellService (@0–@44) — HOW INPUT BECOMES EXECUTION. Execute, complete,
#               history, aliases, variables, environment, jobs, undo,
#               scripts, watchers, bookmarks, guided mode, natural-language
#               interpretation. A REPL asks this. Its types follow it.
#
#   The modality constants (`modeText` etc. below) — open-token
#               vocabulary for input modality, retained as constants.
#
# ── WHAT WAS DELETED AND WHY (A6, W1a) ─────────────────────────────────
#
# `ShellSession` (@0–@76) and `ShellEventStream` are DELETED, with the
# shell-local types only they referenced. That façade owned the
# launcher's runtime view, notifications, clipboard, settings, the
# tray, the portals, search, session control, the panel's one-frame
# aggregate (`getAudioState`/`getNetworkState`/… and their local state
# structs — all deleted, not retained), AI completion, voice/wake-word,
# gestures, handoff, brief mode and context bubbles. Every capability
# it carried has exactly one other home (PLAN §0.3.1); none is
# duplicated here:
#
#   notifications  ->  notification.capnp     settings  ->  settings.capnp
#   clipboard      ->  clipboard.capnp        apps      ->  appindex.capnp
#   tray           ->  tray.capnp (A20: types and verbs MOVED in the
#                     same commit as this deletion, not copied)
#   launcher/search->  appindex.capnp + system_search.capnp
#   audio/network/bluetooth/display/power state -> their own services
#   AI completion  ->  ai.capnp               voice     ->  speech.capnp
#   portals        ->  files.capnp + theme.capnp behind shell surfaces
#   interpreter    ->  ShellService (this file), behind ShellRoot
#
# ── WHY ShellRoot IS A NEW ROOT, NOT ShellService PROMOTED ────────────
#
# validate.py treats a file's FIRST-declared interface as a
# host-injected root. Promoting ShellService to first place would
# lose the Capability gate. ShellRoot exists so the gate survives:
# the interpreter is handed out only against an authority.
#
# Earlier history, for the record: this file once also declared the
# façade above in the present tense, with panel getters retained and
# every method at its original ordinal. That text described a file
# that no longer exists after A6; it is replaced by the deletion
# record above rather than kept as a description of live interfaces.
# ══════════════════════════════════════════════════════════════════════

using T = import "types.capnp";
using import "power.capnp".PowerState;
using C = import "compositor.capnp";
using N = import "notification.capnp";
using CB = import "clipboard.capnp";
using S = import "settings.capnp";
using AI = import "appindex.capnp";
# bluetooth.capnp owns the device and adapter vocabulary; the shell panel reports it, it does not re-declare it.
using B = import "bluetooth.capnp";
using import "capability.capnp".Capability;


# ═══════════════════════════════════════════════════════════════════════════════════════════════════════════════════════
# DELETED SECTIONS (A6, W1a) — nothing in this span describes a live
# interface in this file.
#
# The launcher runtime view, notifications, clipboard, tray, panel
# system-state aggregate, search, portals, settings filter, events,
# query, and the multi-modal/handoff/voice/gesture/brief sections
# that stood here belonged to the deleted ShellSession façade. Their
# homes are recorded in the file header (notification.capnp,
# clipboard.capnp, tray.capnp, appindex.capnp, settings.capnp, the
# audio/network/bluetooth/display/power services, ai.capnp,
# speech.capnp, files.capnp/theme.capnp). The launcher type that
# stood here is deleted with its section: the launcher's runtime
# view is composed by the shell from appindex.capnp (catalog) and
# windowmanager.capnp (running windows), not declared in this file.
# ══════════════════════════════════════════════════════════════════════════════════════════════════

# Input modality vocabulary, retained as constants (the interface that
# carried the modality was deleted with the façade; the spellings
# remain the open tokens a future modality needs no ordinal for).
const modeText       :Text = "text";
const modeVoice      :Text = "voice";
const modeGesture    :Text = "gesture";
const modeMultiModal :Text = "multiModal";
const modeBrief      :Text = "brief";











# Renamed from `GestureEvent`, which collided with input.capnp's
# `GestureEvent` and with a `types.capnp` shadow of it (both the shadow and
# the collision are gone — the foundation copy was deleted in the
# 2026-10-10 integration pass as an unconsumed eternal type, leaving
# input.capnp's live shape as the one gesture event in the tree). This one
# names a shell navigation command; the shared type names a raw input gesture.





# ══════════════════════════════════════════════════════════════════════
# A6 (W1a): ShellSession + ShellEventStream deleted. The interpreter
# (ShellService) keeps its own door: this NEW root interface with a gated
# accessor. It is deliberately NOT ShellService promoted to first
# interface — validate.py treats a file's first-declared interface as a
# host-injected root, which would lose the Capability gate below.
# ══════════════════════════════════════════════════════════════════════

interface ShellRoot {
    sensitive @0 (authority :Capability) -> (service :ShellService);
}

# ══════════════════════════════════════════════════════════════════════
# SHELL SERVICE — the command interpreter surface
#
# `ShellService` answers "run this and tell me what happened". It is
# reached only through the ShellRoot gate above. (The former second
# interface that answered "what is on screen" was the deleted
# ShellSession façade; its capabilities now live in their own
# families — see the file header.)
#
# Two mode axes, deliberately distinct:
#   Input modality (the deleted façade's getSessionMode; the modeText
#       constants above survive as vocabulary) — INPUT MODALITY. How
#       the user communicates: text, voice, gesture, combined.
#   ShellConfig.mode        (below) — EXECUTION MODE. How the interpreter
#       runs: interactive, script, batch, guided. "How is this input run?"
#
# DELIBERATELY OMITTED from the interpreter surface, because another
# family owns each and two answers to one question is a fork:
#   getPrompt/setPrompt — a prompt is a setting (settings.capnp).
#   saveSnapshot/restoreSnapshot/listSnapshots/deleteSnapshots — nothing
#       in the protocol persists interpreter state.
#   clipboard/notification/Bluetooth/voice/wake-word/gesture methods —
#       clipboard.capnp / notification.capnp / bluetooth.capnp /
#       speech.capnp respectively.
#
# ONE DEVIATION from the imported design, recorded deliberately: `format` is
# a `T.MimeType` rather than a local `OutputFormat` enum. A closed enum of
# serialization formats is the doctrine's `logging.capnp LogFormat`
# anti-pattern; an open content type lets a 2046 format be produced with no
# schema change. Everything else is imported as designed.
# ══════════════════════════════════════════════════════════════════════

interface ShellService {
    # Get current interpreter state.
    getState @0 () -> (state :ShellState);

    # Start a new interpreter session.
    start @1 (config :ShellConfig) -> (session :ShellSessionInfo);

    # End the current interpreter session.
    end @2 (sessionId :T.SessionId) -> T.VoidResult;

    # Execute a command (from interactive or script mode).
    execute @3 (input :CommandInput) -> (result :ShellCommandResult);

    # Execute a natural language request (AI-assisted interpretation).
    interpret @4 (request :NaturalLanguageRequest) -> (interpreted :InterpretedCommand);

    # Confirm and execute an interpreted command.
    confirmAndExecute @5 (interpreted :InterpretedCommand, confirm :Bool) -> (result :ShellCommandResult);

    # ── Completion ──────────────────────────────────────────────────────

    # Get completions for partial input.
    complete @6 (input :Text, cursorPosition :UInt32) -> (completions :List(Completion));

    # Get completions for a selector path.
    completeSelector @7 (selector :Text) -> (completions :List(SelectorCompletion));

    # Get completions for a specific domain.
    completeDomain @8 (domain :Text, partial :Text) -> (completions :List(DomainCompletion));

    # ── History ─────────────────────────────────────────────────────────
    #
    # Distinct from any analytics surface, which answers "which
    # commands do I use most often". This answers "what did I run, in what
    # order, and what happened" — per-invocation detail an analytics type
    # would deliberately drop.

    getHistory @9 (filter :HistoryFilter, pagination :T.Pagination)
               -> (entries :List(HistoryEntry), total :UInt64);

    searchHistory @10 (pattern :Text, pagination :T.Pagination)
                  -> (entries :List(HistoryEntry), total :UInt64);

    clearHistory @11 () -> T.VoidResult;

    pinHistoryEntry @12 (entryId :UInt64) -> T.VoidResult;

    # ── Aliases ─────────────────────────────────────────────────────────

    setAlias @13 (name :Text, expansion :Text) -> T.VoidResult;
    removeAlias @14 (name :Text) -> T.VoidResult;
    listAliases @15 () -> (aliases :List(Alias));

    # ── Variables ───────────────────────────────────────────────────────

    setVariable @16 (name :Text, value :Text) -> T.VoidResult;
    # Returns `exists` rather than an error for an unset variable: "not set"
    # is an answer, not a fault.
    getVariable @17 (name :Text) -> (value :Text, exists :Bool);
    listVariables @18 () -> (variables :List(ShellVariable));

    # ── Environment ─────────────────────────────────────────────────────
    # Same `exists` convention as getVariable.

    getEnv @19 (name :Text) -> (value :Text, exists :Bool);
    setEnv @20 (name :Text, value :Text) -> T.VoidResult;
    listEnv @21 () -> (env :List(EnvVariable));

    # ── Jobs ────────────────────────────────────────────────────────────

    listJobs @22 () -> (jobs :List(Job));
    fg @23 (jobId :UInt64) -> T.VoidResult;
    bg @24 (jobId :UInt64) -> T.VoidResult;
    cancelJob @25 (jobId :UInt64) -> T.VoidResult;
    waitForJob @26 (jobId :UInt64, timeout :T.Duration) -> (result :ShellCommandResult);

    # ── Undo ────────────────────────────────────────────────────────────

    undo @27 () -> (result :UndoResult);
    redo @28 () -> (result :UndoResult);
    getUndoStack @29 () -> (stack :List(UndoEntry));

    # ── Script Mode ─────────────────────────────────────────────────────

    runScript @30 (path :Text, args :List(Text)) -> (result :ShellCommandResult);
    validateScript @31 (path :Text) -> (result :ScriptValidationResult);
    getScriptContext @32 () -> (context :ScriptContext);

    # ── Watchers ────────────────────────────────────────────────────────

    listWatchers @33 () -> (watchers :List(WatcherInfo));
    cancelWatcher @34 (watcherId :UInt64) -> T.VoidResult;

    # ── Bookmarks ───────────────────────────────────────────────────────

    bookmark @35 (command :Text, label :Text) -> T.VoidResult;
    listBookmarks @36 () -> (bookmarks :List(Bookmark));
    runBookmark @37 (bookmarkId :UInt64) -> (result :ShellCommandResult);
    removeBookmark @38 (bookmarkId :UInt64) -> T.VoidResult;

    # ── Guided Mode (for non-technical users) ───────────────────────────

    enterGuidedMode @39 (domain :Text) -> (guide :GuidedSession);
    guideNext @40 (sessionId :UInt64) -> (step :GuidedStep);
    guideInput @41 (sessionId :UInt64, input :Text) -> (result :GuidedStepResult);
    exitGuidedMode @42 (sessionId :UInt64) -> T.VoidResult;

    # ── Undoable Operations Registry ────────────────────────────────────

    registerUndoable @43 (operation :UndoableOperation) -> T.VoidResult;
    isUndoable @44 (command :Text) -> (undoable :Bool, description :Text);
}

# ── Interpreter state and configuration ────────────────────────────────

# Execution mode. NOT the same axis as input modality (the constants
# above) — see the file header.
enum ShellMode {
    # Absent means the backend decides; it must never silently mean a
    # specific paradigm value.
    unspecified @0;
    interactive @1;
    guided @2;
    script @3;
    batch @4;
    remote @5;
    voice @6;
    minimal @7;
    custom @8;
}

struct ShellState {
    sessionId @0 :T.SessionId;
    mode @1 :ShellMode;
    # Absolute path of the working directory. Always absolute, never "~/x" —
    # the shell resolves the tilde, and reporting the unresolved form would
    # make a client display a path that does not exist.
    currentDirectory @2 :T.FilePath;
    # Exit status of the last command. T.ExitStatus, not a raw Int32.
    lastExitStatus @3 :T.ExitStatus;
    lastCommand @4 :Text;
    activeJobs @5 :UInt32;
    activeWatchers @6 :UInt32;
    uptime @7 :T.Duration;
    commandCount @8 :UInt64;
    undoStackSize @9 :UInt32;
    # User this session runs as. T.UserId, not Text — the untyped version
    # invited callers to pass a username where a numeric id was expected.
    userId @10 :T.UserId;
    aiAssistEnabled @11 :Bool;
    theme @12 :ShellTheme;
    metadata @13 :T.StringMap;
}

struct ShellConfig {
    mode @0 :ShellMode;
    theme @1 :ShellTheme;
    historySize @2 :UInt32;
    # Initial prompt configuration. At runtime the prompt is a setting
    # (settings.capnp owns every setting value).
    prompt @3 :PromptConfig;
    aiAssistEnabled @4 :Bool;
    # Ask confirmation for destructive operations.
    confirmDestructive @5 :Bool;
    autoCorrect @6 :Bool;
    smartSuggestions @7 :Bool;
    verboseErrors @8 :Bool;
    colorOutput @9 :Bool;
    compactMode @10 :Bool;
    # Maximum undo levels (0 = unlimited).
    maxUndoLevels @11 :UInt32;
    keybindings @12 :KeyBindingProfile;
    defaultFormat @13 :T.MimeType;
    metadata @14 :T.StringMap;
}

# The interpreter session RECORD — the state a `ShellService.start` hands
# back. Named `ShellSessionInfo` (not bare `Session`): historically this
# file also declared a session *service* beside this record, and the two
# shared the bare name until the 2026-10-10 integration pass. That
# service was deleted by A6 (above); the record keeps the disambiguated
# name, because same-file name collisions are the defect E12 exists to
# stop and a name that has to be disambiguated by which declaration you
# happen to be looking at is not disambiguated.
struct ShellSessionInfo {
    sessionId @0 :T.SessionId;
    config @1 :ShellConfig;
    startedAt @2 :T.Timestamp;
    # Capabilities the session was actually granted, after handshake
    # attenuation. NOT what the shell supports — a session that was refused
    # clipboard still runs, and claiming otherwise is the same
    # supported-vs-granted confusion that makes a capability list a lie.
    granted @3 :List(C.GrantedCapability);
    # Capabilities the handshake refused, with the reason.
    denied @4 :List(C.DeniedCapability);
    metadata @5 :T.StringMap;
}

# ── Execution ──────────────────────────────────────────────────

struct CommandInput {
    text @0 :Text;
    # Whether this came from an interactive session (affects confirmation
    # prompts and history recording, not execution).
    interactive @1 :Bool;
    # Suppress confirmation prompts. A script setting, not a caller override.
    force @2 :Bool;
    format @3 :T.MimeType;
    # Piped stdin for this command.
    pipeInput @4 :T.DataHandle;
    # Zero duration means no timeout. A caller wanting "never time out" and
    # a caller who forgot to set it are indistinguishable here, which is why
    # this is spelled out rather than left to convention.
    timeout @5 :T.Duration;
    metadata @6 :T.StringMap;
}

# Named ShellCommandResult, not CommandResult: cli.capnp already owns
# CommandResult for the execution service. Two types, one name, different
# owners is how a client ends up reading the wrong one.
struct ShellCommandResult {
    # Structured exit status. Not a raw Int32.
    exitStatus @0 :T.ExitStatus;
    # Human-readable output.
    output @1 :Text;
    # Structured data output, in the format `format` named. Empty when the
    # command produced no structured output — which is most of them.
    data @2 :T.DataHandle;
    # Error message, populated when exitStatus is a failure.
    error @3 :T.Error;
    # Suggested fix, when the shell has one. Empty means it does not; a
    # generic "try --help" here would be noise on every failure.
    suggestion @4 :Text;
    duration @5 :T.Duration;
    # Whether this command can be undone.
    undoable @6 :Bool;
    # The command that reverses it. Empty when `undoable` is false.
    undoCommand @7 :Text;
    # Non-fatal warnings.
    warnings @8 :List(T.Warning);
    # Output was truncated to fit. Always paired with totalItems so a client
    # can say "showing 100 of 4000" instead of silently showing a prefix.
    truncated @9 :Bool;
    totalItems @10 :UInt32;
    metadata @11 :T.StringMap;
}

# ── Natural language ──────────────────────────────────────────────────

struct NaturalLanguageRequest {
    text @0 :Text;
    context @1 :InterpretContext;
    # Execute without asking when confidence is at or above
    # confidenceThreshold. Both false and a zero threshold must be handled:
    # zero here means "never auto-execute", not "no threshold".
    autoExecute @2 :Bool;
    confidenceThreshold @3 :Float32;
    metadata @4 :T.StringMap;
}

struct InterpretContext {
    currentDirectory @0 :T.FilePath;
    recentCommands @1 :List(Text);
    # What the user is currently working with.
    currentDomain @2 :Text;
    availableApps @3 :List(T.AppId);
    # Brief system-state summary for the interpreter's benefit.
    systemState @4 :Text;
    metadata @5 :T.StringMap;
}

struct InterpretedCommand {
    commands @0 :List(Text);
    # Confidence in [0,1]. This is the interpreter's own estimate and is
    # explicitly not a probability; a client must not present it as one.
    confidence @1 :Float32;
    # What will happen, in words.
    explanation @2 :Text;
    destructive @3 :Bool;
    domains @4 :List(Text);
    requiresConfirmation @5 :Bool;
    # Alternatives offered when confidence is low. Empty is meaningful: the
    # interpreter had exactly one reading.
    alternatives @6 :List(InterpretedCommand);
    # How to reverse this, when it is reversible. Empty when it is not.
    undoDescription @7 :Text;
    metadata @8 :T.StringMap;
}

# ── Completion ──────────────────────────────────────────────────

struct Completion {
    text @0 :Text;
    description @1 :Text;
    kind @2 :Text;
    # Whether this completion takes a value after it.
    requiresValue @3 :Bool;
    valueExample @4 :Text;
    # Relevance for sorting. Higher sorts first; the shell decides the scale,
    # so only relative order is meaningful.
    relevance @5 :Float32;
    metadata @6 :T.StringMap;
}

struct SelectorCompletion {
    path @0 :Text;
    # Current value, when readable. `currentValueValid` false means the
    # selector exists but could not be read — different from "it is empty",
    # which is a real value a client should show.
    currentValue @1 :Text;
    currentValueValid @2 :Bool;
    valueType @3 :Text;
    description @4 :Text;
    metadata @5 :T.StringMap;
}

struct DomainCompletion {
    command @0 :Text;
    description @1 :Text;
    syntax @2 :Text;
    examples @3 :List(Text);
    metadata @4 :T.StringMap;
}

# ── History ───────────────────────────────────────────────────

struct HistoryEntry {
    id @0 :UInt64;
    command @1 :Text;
    timestamp @2 :T.Timestamp;
    exitStatus @3 :T.ExitStatus;
    duration @4 :T.Duration;
    directory @5 :T.FilePath;
    pinned @6 :Bool;
    tags @7 :List(Text);
    metadata @8 :T.StringMap;
}

struct HistoryFilter {
    # Substring match. Empty matches everything — stated because a caller
    # passing "" and a caller forgetting the field are otherwise
    # indistinguishable.
    pattern @0 :Text;
    # Exit status to filter by. `filterByStatus` false means "any status",
    # which is why this is not a magic sentinel value.
    exitStatus @1 :T.ExitStatus;
    filterByStatus @2 :Bool;
    directory @3 :T.FilePath;
    since @4 :T.Timestamp;
    tags @5 :List(Text);
    pinnedOnly @6 :Bool;
    metadata @7 :T.StringMap;
}

# ── Aliases, variables, environment ───────────────────────────

struct Alias {
    name @0 :Text;
    expansion @1 :Text;
    useCount @2 :UInt64;
    createdAt @3 :T.Timestamp;
    metadata @4 :T.StringMap;
}

struct ShellVariable {
    name @0 :Text;
    value @1 :Text;
    exported @2 :Bool;
    readOnly @3 :Bool;
    # Where this value came from: "user", "script", "default", or a specific
    # file path. Free text because it names sources this schema does not
    # enumerate, and an enum here would be a second authority on a concept
    # (setting provenance) that settings.capnp's SettingSource already owns.
    source @4 :Text;
    metadata @5 :T.StringMap;
}

struct EnvVariable {
    name @0 :Text;
    value @1 :Text;
    # "system", "shell", or an application name.
    source @2 :Text;
    metadata @3 :T.StringMap;
}

# ── Jobs ──────────────────────────────────────────────────────

struct Job {
    id @0 :UInt64;
    command @1 :Text;
    # The process behind this job. A shell-internal job has no process, so
    # `pidValid` is false and `pid` is meaningless — a shell that can run a
    # job without a pid cannot invent one.
    pid @2 :T.ProcessId;
    state @3 :Text;
    startedAt @4 :T.Timestamp;
    hasOutput @5 :Bool;
    pidValid @6 :Bool;
    # Last N lines. Empty with hasOutput true means output exists but no
    # preview was captured, which is different from "no output".
    outputPreview @7 :Text;
    metadata @8 :T.StringMap;
}

# ── Undo ──────────────────────────────────────────────────────

struct UndoResult {
    union {
        success @0 :UndoSuccess;
        failed  @1 :T.Error;
        unknown @2 :Void;
    }
}

struct UndoSuccess {
    # What was undone or redone.
    description @0 :Text;
    # The command that was undone.
    command @1 :Text;
    metadata @2 :T.StringMap;
}

struct UndoEntry {
    id @0 :UInt64;
    command @1 :Text;
    description @2 :Text;
    timestamp @3 :T.Timestamp;
    domain @4 :Text;
    # Whether this can be undone. An entry that reached the undo stack but is
    # not reversible is normal — `undo` skips it and says so.
    undoable @5 :Bool;
    reverseCommand @6 :Text;
    metadata @7 :T.StringMap;
}

struct UndoableOperation {
    command @0 :Text;
    description @1 :Text;
    domain @2 :Text;
    undoCommand @3 :Text;
    # Some operations are only reversible within a window.
    expiresAt @4 :T.Timestamp;
    metadata @5 :T.StringMap;
}

# ── Watchers, bookmarks, scripts ──────────────────────────────

struct WatcherInfo {
    id @0 :UInt64;
    domain @1 :Text;
    command @2 :Text;
    startedAt @3 :T.Timestamp;
    eventCount @4 :UInt64;
    lastEvent @5 :T.Timestamp;
    # Whether the watcher has already expired by its own condition. Distinct
    # from cancelled, which means something stopped it deliberately.
    expired @6 :Bool;
    metadata @7 :T.StringMap;
}

struct Bookmark {
    id @0 :UInt64;
    label @1 :Text;
    command @2 :Text;
    createdAt @3 :T.Timestamp;
    useCount @4 :UInt64;
    tags @5 :List(Text);
    metadata @6 :T.StringMap;
}

# Errors are routable, not prose: a script editor can jump to a line and
# show a severity, which a `List(Text)` cannot express.
struct ScriptValidationResult {
    union {
        ok      @0 :Void;
        errors  @1 :List(ScriptError);
        unknown @2 :Void;
    }
}

struct ScriptError {
    line @0 :UInt32;
    column @1 :UInt32;
    message @2 :Text;
    severity @3 :Text;
    metadata @4 :T.StringMap;
}

struct ScriptContext {
    path @0 :T.FilePath;
    line @1 :UInt32;
    variables @2 :List(ShellVariable);
    # Nested script call stack, innermost last.
    callStack @3 :List(T.FilePath);
    metadata @4 :T.StringMap;
}

# ── Theme ─────────────────────────────────────────────────────
#
# shell.capnp's own theming pipeline described the SESSION's theme handling.
# These describe the interpreter's own output styling — a narrower thing,
# and deliberately so.

enum KeyBindingProfile {
    # Absent means the backend decides; it must never silently mean a
    # specific paradigm value.
    unspecified @0;
    emacs @1;
    vi @2;
    custom @3;
}

struct ShellTheme {
    name @0 :Text;
    accent @1 :Text;
    successColor @2 :Text;
    errorColor @3 :Text;
    warningColor @4 :Text;
    infoColor @5 :Text;
    mutedColor @6 :Text;
    unicode @7 :Bool;
    emoji @8 :Bool;
    tableStyle @9 :Text;
    metadata @10 :T.StringMap;
}

# ── Prompt (session-start value only; see ShellService's note) ──

struct PromptConfig {
    # Template with ${user}, ${hostname}, ${cwd}, ${git_branch},
    # ${exit_code}, ${battery}, ${time}, ${job_count}, ${depth}.
    template @0 :Text;
    rightTemplate @1 :Text;
    # Prompt character. Empty means "the shell's default", NOT "no prompt" —
    # a shell that shows nothing is a distinct state and needs its own value.
    char @2 :Text;
    errorChar @3 :Text;
    showGit @4 :Bool;
    showBattery @5 :Bool;
    showTime @6 :Bool;
    showJobs @7 :Bool;
    showDuration @8 :Bool;
    # Minimum duration before the prompt shows one.
    durationThreshold @9 :Float32;
    # Multi-line prompt; each entry is one template.
    lines @10 :List(Text);
    metadata @11 :T.StringMap;
}

# ── Guided mode ───────────────────────────────────────────────

struct GuidedSession {
    sessionId @0 :UInt64;
    domain @1 :Text;
    description @2 :Text;
    totalSteps @3 :UInt32;
    currentStep @4 :UInt32;
    metadata @5 :T.StringMap;
}

struct GuidedStep {
    stepNumber @0 :UInt32;
    title @1 :Text;
    description @2 :Text;
    inputType @3 :Text;
    options @4 :List(GuidedOption);
    example @5 :Text;
    optional @6 :Bool;
    defaultValue @7 :Text;
    # Validation pattern, when this step validates its input. Empty means
    # the step accepts anything.
    validation @8 :Text;
    metadata @9 :T.StringMap;
}

struct GuidedOption {
    value @0 :Text;
    label @1 :Text;
    description @2 :Text;
    metadata @3 :T.StringMap;
}

struct GuidedStepResult {
    union {
        step    @0 :GuidedStep;
        done    @1 :Void;
        error   @2 :T.Error;
        unknown @3 :Void;
    }
}

@0xa1b2c3d4e5f60008;
# SPDX-License-Identifier: Busl-1.1

using T = import "types.capnp";

# ═══════════════════════════════════════════════════════════════════════
# Input - per-device input state, layouts, modifiers, idle, emulation,
#         rumble, surface grab, gestures, biometrics, hotplug.
#
# Improvements (audit-3):
#   - All list-returning methods paginated with T.Pagination (Rule 9).
#   - emulateKey and KeyTrigger.key use T.KeyCode (was bare UInt32) (Rule 2).
#
# Improvements (audit-5):
#   - BindingScope.seatId changed from bare Text to T.SeatId (Rule 2).
#
# ── THE KEY-CODE DOMAIN (published, not frozen) ──────────────────────────
# T.KeyCode.code is a USB HID keyboard/usage-page-0x07 usage id: the one
# code space that is already published, stable across every keyboard ever
# shipped, and independent of any OS's private numbering (Linux KEY_*,
# macOS kVK_*, Windows VK_*). A backend translates its native scancode to
# the HID usage; a consumer translates back. It is NOT an enum in this
# file, because a 2046 keyboard may carry a usage this revision has never
# seen — the code space is open by construction and needs no ordinal.
#
# The raw, untranslated event travels as KeyboardEvent.scancode (PS/2
# set-1 make code or USB HID usage) with KeyboardEvent.text as the
# translated Unicode. Emulation (emulateKey) takes T.KeyCode; observation
# (subscribeInputEvents) delivers both. One value space, published here.
# ═══════════════════════════════════════════════════════════════════════

interface Input {
    # ── Layouts ──
    getLayouts @0 (page :T.Pagination) -> (layouts :List(KeyboardLayout));
    getActiveLayout @1 () -> (layout :KeyboardLayout);
    setLayout @2 (layoutId :T.KeyboardLayoutId) -> T.VoidResult;
    subscribeLayout @3 () -> (subscription :LayoutSubscription);
    pullLayout @4 (subscription :LayoutSubscription) -> (layout :KeyboardLayout);

    # ── Modifiers / Idle ──
    getModifiers @5 () -> (state :T.ModifierState);
    subscribeModifiers @6 () -> (subscription :ModifierSubscription);
    pullModifiers @7 (subscription :ModifierSubscription) -> (state :T.ModifierState);

    getIdleTime @8 () -> (idleTime :T.Duration);
    getIdleTimeout @9 () -> (timeout :T.Duration);
    setIdleTimeout @10 (timeout :T.Duration) -> T.VoidResult;
    subscribeIdle @11 () -> (subscription :IdleSubscription);
    pullIdle @12 (subscription :IdleSubscription) -> (idleTime :T.Duration);

    # ── Devices & subkinds ──
    listDevices @13 (page :T.Pagination) -> (devices :List(InputDevice));
    getDevice @14 (deviceId :T.DeviceId) -> (device :InputDevice);
    subscribeDevices @15 (filter :InputDeviceFilter) -> (subscription :InputDeviceSubscription);
    pullDevices @16 (subscription :InputDeviceSubscription) -> (events :List(DeviceEvent));

    getGamepads @17 () -> (gamepads :List(GamepadState));
    subscribeGamepads @18 () -> (subscription :GamepadSubscription);
    pullGamepads @19 (subscription :GamepadSubscription) -> (states :List(GamepadState));

    # ── Haptics / Rumble ──
    # Intensity values are normalized 0.0..1.0. Duration is explicit T.Duration.
    playRumble @20 (deviceId :T.DeviceId, weak :Float32, strong :Float32, duration :T.Duration) -> T.VoidResult;
    stopRumble @21 (deviceId :T.DeviceId) -> T.VoidResult;
    engageHaptic @22 (deviceId :T.DeviceId, waveform :HapticWaveform) -> (instanceId :UInt64);
    stopHaptic @23 (deviceId :T.DeviceId, instanceId :UInt64) -> T.VoidResult;

    # ── Key bindings / shortcuts ──
    registerKeyBinding @24 (binding :KeyBinding) -> (id :T.KeyBindingId);
    unregisterKeyBinding @25 (id :T.KeyBindingId) -> T.VoidResult;
    listKeyBindings @26 (page :T.Pagination) -> (bindings :List(KeyBinding));

    # ── Emulation ──
    emulateKey @27 (key :T.KeyCode, pressed :Bool, mods :T.ModifierState) -> T.VoidResult;
    emulateSequence @28 (text :Text) -> T.VoidResult;

    # ── Surface-level input grab ──
    grab @29 (surfaceId :T.SurfaceId) -> T.VoidResult;
    releaseGrab @30 () -> T.VoidResult;
    isGrabbed @31 () -> (grabbed :Bool, surfaceId :T.SurfaceId);

    # ── Biometrics ──
    listBiometricsTemplates @32 (modality :BiometricModality, page :T.Pagination) -> (templates :List(InputBiometricTemplate));
    enrollBiometric @33 (modality :BiometricModality, name :Text) -> (template :InputBiometricTemplate);
    removeBiometric @34 (templateId :T.BiometricTemplateId) -> T.VoidResult;

    # ── Gestures (system-wide) ──
    registerGesture @35 (gesture :GestureDef) -> (id :T.GestureId);
    unregisterGesture @36 (id :T.GestureId) -> T.VoidResult;
    listGestures @37 (page :T.Pagination) -> (gestures :List(GestureDef));
    subscribeGestures @38 () -> (subscription :GestureSubscription);
    pullGestures @39 (subscription :GestureSubscription) -> (events :List(GestureEvent));

    # ── Audit-7: device-specific capability queries ──
    getEyeTrackerInfo @40 (deviceId :T.DeviceId) -> (info :EyeTrackerInfo);
    getVoiceInputInfo @41 (deviceId :T.DeviceId) -> (info :VoiceInputDeviceInfo);
    getBrainInputInfo @42 (deviceId :T.DeviceId) -> (info :BrainInputInfo);
    getSpatialInputInfo @43 (deviceId :T.DeviceId) -> (info :SpatialInputInfo);
    getDigitalCrownInfo @44 (deviceId :T.DeviceId) -> (info :DigitalCrownInfo);
    getCabinAttentionInfo @45 (deviceId :T.DeviceId) -> (info :CabinAttentionInfo);

    # ── Audit-9: extended input event subscription ──
    subscribeInputEvents @46 (filter :InputDeviceFilter) -> (subscription :InputEventSubscription);
    pullInputEvents @47 (subscription :InputEventSubscription) -> (events :List(InputEvent));

    # Audit-10: input event replay/macro for recording and replaying sequences.
    createInputMacro @48 (name :Text, events :List(InputEvent)) -> (macroId :UInt64);
    deleteInputMacro @49 (macroId :UInt64) -> T.VoidResult;
    listInputMacros @50 (page :T.Pagination) -> (macros :List(InputMacroInfo));
    replayInputMacro @51 (macroId :UInt64, speed :Float32, loop :Bool) -> T.VoidResult;
    stopInputMacro @52 (macroId :UInt64) -> T.VoidResult;
    getInputMacroInfo @53 (macroId :UInt64) -> (info :InputMacroInfo);

    # Audit-10: gesture learning for teaching custom gestures.
    startGestureLearning @54 (gestureKind :GestureKind) -> (sessionId :UInt64);
    addGestureSample @55 (sessionId :UInt64, points :List(TouchPoint)) -> T.VoidResult;
    finalizeLearnedGesture @56 (sessionId :UInt64, name :Text) -> (gestureId :T.GestureId);
    cancelGestureLearning @57 (sessionId :UInt64) -> T.VoidResult;

    # Audit-10: multi-device coordination.
    getDeviceCoordination @58 (deviceIds :List(T.DeviceId)) -> (coordination :DeviceCoordination);
    setDeviceCoordination @59 (coordination :DeviceCoordination) -> T.VoidResult;
}

interface LayoutSubscription {
    pull @0 () -> (layout :KeyboardLayout);
    cancel @1 () -> T.VoidResult;
}
interface ModifierSubscription {
    pull @0 () -> (state :T.ModifierState);
    cancel @1 () -> T.VoidResult;
}
interface IdleSubscription {
    pull @0 () -> (idleTime :T.Duration);
    cancel @1 () -> T.VoidResult;
}
interface InputDeviceSubscription {
    pull @0 () -> (events :List(DeviceEvent));
    cancel @1 () -> T.VoidResult;
}
interface GamepadSubscription {
    pull @0 () -> (states :List(GamepadState));
    cancel @1 () -> T.VoidResult;
}
interface GestureSubscription {
    pull @0 () -> (events :List(GestureEvent));
    cancel @1 () -> T.VoidResult;
}

struct KeyboardLayout {
    id @0 :T.KeyboardLayoutId;
    name @1 :Text;
    vendor @2 :Text;
    options @3 :List(Text);
    # Backend-specific layout rules file (e.g. XKB rules on Linux) — optional.
    rules @4 :Text;
    # ISO layout identifier.
    isoCode @5 :Text;
    extensions @6 :T.StringMap; # open; backend-declared keys
}

struct InputDevice {
    id @0 :T.DeviceId;
    name @1 :Text;
    kind @2 :InputDeviceKind;
    # Whether the device is currently enabled.
    enabled @3 :Bool = true;
    # Vendor identifier (USB/PCI vendor, or backend-specific).
    vendorId @4 :UInt16;
    # Product identifier.
    productId @5 :UInt16;
    # Battery level (0-100). 0xFFFF if unknown.
    batteryPercent @6 :UInt16;
    # Whether the device supports haptic feedback.
    haptic @7 :Bool;
    # Backend-specific metadata (formerly `sysPath`).
    backendSpecific @8 :T.StringMap;
}

enum InputDeviceKind {
    unknown @0;       # Backend could not determine
    keyboard @1;
    pointer @2;
    touchpad @3;
    touch @4;
    mouse @5;
    gamepad @6;
    joystick @7;
    tablet @8;
    stylus @9;
    microphone @10;
    fingerprintReader @11;
    faceAuthCamera @12;
    irisScanner @13;
    voiceAuthMic @14;
    pen @15;
    airGesture @16;
    hapticsOnly @17;
    other @18;
    eyeTracker @19;
    voiceInput @20;
    brainInput @21;
    spatialInput @22;
    digitalCrown @23;
    cabinAttention @24;
    custom @25;
}

struct InputDeviceFilter {
    kinds @0 :List(InputDeviceKind);
    vendorId @1 :UInt16;
    productId @2 :UInt16;
    onlyEnabled @3 :Bool = true;
    # Audit-9: typed capability flags — the single capability-filter
    # mechanism. The former open Text list (`requireCapabilities`) is
    # deleted: a capability is a typed reference, not a name string, and
    # two filters that disagree on spelling cannot both be right.
    requireCapabilityFlags @4 :List(InputCapability);
}

# Unknown values are ignored, never rejected (ai.capnp:43-47).
struct UnknownInputEvent {
    typeId @0 :UInt64;
    payload @1 :T.DataHandle;
    extensions @2 :T.StringMap; # open; backend-declared keys
}

struct DeviceEvent {
    union {
        added @0 :InputDevice;
        removed @1 :InputDevice;
        enabled @2 :EnabledChange;
        battery @3 :BatteryChange;
        upgraded @4 :InputDevice;
        unknown @5 :UnknownInputEvent;
    }
}

struct EnabledChange {
    deviceId @0 :T.DeviceId;
    previousEnabled @1 :Bool;
    currentEnabled @2 :Bool;
}

struct BatteryChange {
    deviceId @0 :T.DeviceId;
    previousPercent @1 :UInt16;
    currentPercent @2 :UInt16;
}

# Analog gamepad input — `values :List(Float32)` is the broad
# catch-all (triggers / axes). `buttonsBool :List(Bool)` gives clean
# boolean button state without resolution.
struct GamepadState {
    id @0 :T.DeviceId;
    name @1 :Text;
    # Float-axis values (-1.0..+1.0 typically).
    values @2 :T.DataHandle;
    # Digital bits — one per physical button.
    buttonsBool @3 :T.DataHandle;
    # Hat switch values (-1, 0, 1) per hat; empty if no hats.
    hats @4 :T.DataHandle;
    # Battery / power.
    batteryPercent @5 :UInt16;
    # Touchpad mode if any (DS4-style).
    touchpad @6 :TouchpadState;
    # Carry-flag: a frame was just dropped to keep latency low.
    dropped @7 :Bool;
    extensions @8 :T.StringMap; # open; backend-declared keys
}

struct TouchpadState {
    width @0 :UInt32;
    height @1 :UInt32;
    active @2 :Bool;
    points @3 :List(TouchPoint);
}

struct TouchPoint {
    slot @0 :UInt32;
    position @1 :T.Vec2i;
    pressure @2 :Float32;
    # Stylus-specific extras when known.
    tilt @3 :Float32;
    barrelRotation @4 :UInt16;
    tool @5 :StylusTool;
}

enum StylusTool {
    unknown @0;
    pen @1;
    eraser @2;
    brush @3;
    pencil @4;
    airbrush @5;
    finger @6;
    palmReject @7;
    custom @8;
}

# ── Haptic playback ──
struct HapticWaveform {
    # Waveform shape, backend-decoded.
    pattern @0 :HapticPattern;
    # Continuous-amplitude stream (amplitude 0.0..1.0).
    amplitudeEnvelope @1 :T.DataHandle;
    duration @2 :T.Duration;
    # Replay count: zero = loop forever.
    loop @3 :UInt32 = 0;
    # Audit-9: explicit amplitude points with timestamps.
    # Use instead of amplitudeEnvelope when precise timing is needed.
    amplitudePoints @4 :List(AmplitudePoint);
    extensions @5 :T.StringMap; # open; backend-declared keys
}

enum HapticPattern {
    unknown @0;       # Backend could not determine
    click @1;
    doubleClick @2;
    tick @3;
    thud @4;
    alert @5;
    error @6;
    notification @7;
    custom @8;
    ringing @9;
    silence @10;
}

# ── Key bindings (global/system shortcuts) ──
struct KeyBinding {
    id @0 :T.KeyBindingId;
    # Which key (logical name or scancode).
    trigger @1 :KeyTrigger;
    # What to invoke when triggered.
    action @2 :KeyAction;
    # Optional application/service context this binding is scoped to.
    scope @3 :BindingScope;
    extensions @4 :T.StringMap; # open; backend-declared keys
}

struct KeyTrigger {
    key @0 :T.KeyCode;
    modifiers @1 :T.ModifierState;
    # Whether this triggers on key-down (true) or key-up (false).
    onPress @2 :Bool = true;
    # Whether to also activate when keys are held.
    holdable @3 :Bool = false;
}

# What to invoke when a binding triggers.
#
# `runCommand` is deliberately absent: a binding is a persistent, unattended
# action, and executing a command string from it is an unauthenticated
# remote-code-execution path (the exact anti-pattern ai.capnp:324-327
# removed from ToolRegistry.invoke). A key binding may address a surface,
# an intent, or a haptic waveform — all typed references. Anything that
# needs to run code must hold a capability for it, which a binding is not.
struct KeyAction {
    union {
        # A URI to open. T.Uri, not Text: the value is parsed, compared and
        # resolved by consumers.
        sendUri @0 :T.Uri;
        activateSurface @1 :T.SurfaceId;
        invokeIntent @2 :IntentReference;
        triggerHaptic @3 :HapticWaveform;
        custom @4 :T.StringMap;
    }
}

struct IntentReference {
    action @0 :Text;
    dataUri @1 :Text;
    mimeType @2 :Text;
    extras @3 :T.StringMap;
}

struct BindingScope {
    # Empty = global/system binding.
    surfaceId @0 :T.SurfaceId;
    applicationId @1 :T.AppId;
    seatId @2 :T.SeatId;
}

# ── Biometrics (high-level reference, biometric.capnp is the spec) ──
enum BiometricModality {
    unknown @0;       # Backend could not determine
    fingerprint @1;
    face @2;
    iris @3;
    voice @4;
    custom @5;
}

struct InputBiometricTemplate {
    id @0 :T.BiometricTemplateId;
    modality @1 :BiometricModality;
    name @2 :Text;
    # When the template was created (wall clock).
    enrolledAt @3 :T.Timestamp;
    # Last successful use.
    lastUsedAt @4 :T.Timestamp;
    # How often it has matched.
    useCount @5 :UInt64;
    extensions @6 :T.StringMap; # open; backend-declared keys
}

# ── Gestures system-wide ──
struct GestureDef {
    id @0 :T.GestureId;
    kind @1 :GestureKind;
    # Number of touch points required to match (1 for tap, 2 for pinch).
    touches @2 :UInt32;
    # Threshold scalar (0..1).
    threshold @3 :Float32;
    # Where the gesture is session-bound to a surface (or empty = global).
    surfaceId @4 :T.SurfaceId;
}

enum GestureKind {
    unknown @0;       # Backend could not determine
    tap @1;
    doubleTap @2;
    longPress @3;
    drag @4;
    pinch @5;
    spread @6;
    rotate @7;
    edgeSwipe @8;
    doubleEdgeSwipe @9;
    twoFingerTap @10;
    threeFingerTap @11;
    fourFingerTap @12;
    pinchToZoom @13;
    swipeLeft @14;
    swipeRight @15;
    swipeUp @16;
    swipeDown @17;
    circle @18;
    tripleTap @19;
    fourFingerSwipeUp @20;
    fourFingerSwipeDown @21;
    knuckleTap @22;
    pressure @23;
    freeform @24;
    custom @25;
}

struct GestureEvent {
    gestureId @0 :T.GestureId;
    timestamp @1 :T.Timestamp;
    surfaceId @2 :T.SurfaceId;
    position @3 :T.Vec2i;
    scale @4 :Float32;
    rotation @5 :Float32;
    velocity @6 :T.Vec2;
    touches @7 :List(TouchPoint);
}

# ═══════════════════════════════════════════════════════════════════════
# Audit-7: Extended input modality support
#
# Eye-tracking, voice input, brain-computer interface, AR/VR spatial
# input, digital crown (wearables), and cabin attention (automotive).
# These structs describe device capabilities and events for each
# extended input modality. Zero-cost: inline structs, no heap.
# ═══════════════════════════════════════════════════════════════════════

# ── Eye Tracking ──────────────────────────────────────────────

struct EyeTrackerInfo {
    type @0 :EyeTrackingType;
    # Accuracy in degrees of visual angle.
    accuracy @1 :Float32;
    # Precision in degrees of visual angle.
    precision @2 :Float32;
    # Sampling rate in Hz.
    samplingRate @3 :UInt32;
    latency @4 :T.Duration;
    # Whether the device supports calibration.
    calibration @5 :Bool;
    # Whether the device compensates for head movement.
    headMovement @6 :Bool;
}

enum EyeTrackingType {
    unknown @0;       # Backend could not determine
    remote @1;           # Screen-mounted tracker
    wearable @2;         # Glasses-mounted tracker
    integrated @3;       # Built into display
    custom @4;
}

struct EyeTrackingEvent {
    # Gaze position (normalized 0-1 in screen coordinates).
    gaze @0 :T.Vec2;
    # Pupil diameter in millimeters.
    pupil @1 :Float32;
    blink @2 :Bool;
    # Whether this is a fixation (stable gaze).
    fixation @3 :Bool;
    # Whether this is a saccade (rapid eye movement).
    saccade @4 :Bool;
    timestamp @5 :T.Timestamp;
}

# ── Voice Input Device ────────────────────────────────────────

struct VoiceInputDeviceInfo {
    type @0 :VoiceInputType;
    # Number of microphones in the array.
    array @1 :UInt32;
    noiseReduction @2 :Bool;
    echoCancellation @3 :Bool;
    beamforming @4 :Bool;
    # Whether the device supports wake word detection.
    wakeWord @5 :Bool;
}

enum VoiceInputType {
    unknown @0;       # Backend could not determine
    nearfield @1;        # Close-talk microphone
    farfield @2;         # Far-field microphone array
    ambient @3;          # Ambient sound capture
    bone @4;             # Bone conduction
    custom @5;
}

# ── Brain-Computer Interface ──────────────────────────────────

struct BrainInputInfo {
    type @0 :BrainInputType;
    # Number of EEG/EMG channels.
    channels @1 :UInt32;
    # Sampling rate in Hz.
    samplingRate @2 :UInt32;
    # ADC resolution in bits.
    resolution @3 :UInt32;
    latency @4 :T.Duration;
    # Whether the device supports mental state classification.
    classification @5 :Bool;
}

enum BrainInputType {
    unknown @0;       # Backend could not determine
    eeg @1;             # Electroencephalography
    emg @2;             # Electromyography
    fnirs @3;           # Functional near-infrared spectroscopy
    custom @4;
}

struct BrainInputEvent {
    # Decoded command string from neural signal processing.
    command @0 :Text;
    confidence @1 :Float32;
    mentalState @2 :MentalState;
    timestamp @3 :T.Timestamp;
    extensions @4 :T.StringMap; # open; backend-declared keys
}

enum MentalState {
    unknown @0;       # Backend could not determine
    relaxed @1;
    focused @2;
    stressed @3;
    drowsy @4;
    custom @5;
}

# ── AR/VR Spatial Input ───────────────────────────────────────

struct SpatialInputInfo {
    tracking @0 :SpatialTrackingType;
    handTracking @1 :Bool;
    eyeTracking @2 :Bool;
    headTracking @3 :Bool;
    bodyTracking @4 :Bool;
    # Whether the device provides environment understanding (mesh, planes).
    environment @5 :Bool;
    # Whether the device handles occlusion (virtual objects behind real objects).
    occlusion @6 :Bool;
}

enum SpatialTrackingType {
    unknown @0;       # Backend could not determine
    insideOut @1;        # Camera-based (Quest, Vision Pro)
    outsideIn @2;        # External sensors (Vive)
    hybrid @3;           # Combination
    custom @4;
}

struct SpatialInputEvent {
    kind @0 :SpatialInputKind;
    # 2D screen-space position.
    position @1 :T.Vec2;
    # 3D pose (position + rotation) in world space.
    pose @2 :T.SpatialPose;
    confidence @3 :Float32;
    timestamp @4 :T.Timestamp;
}

enum SpatialInputKind {
    unknown @0;       # Backend could not determine
    hand @1;
    eye @2;
    head @3;
    body @4;
    controller @5;
    custom @6;
}


# ── Digital Crown (Watch) ─────────────────────────────────────

struct DigitalCrownInfo {
    # Whether the crown supports rotation.
    rotation @0 :Bool;
    # Whether the crown supports press.
    press @1 :Bool;
    doublePress @2 :Bool;
    longPress @3 :Bool;
    # Whether the crown provides haptic feedback on rotation.
    haptic @4 :Bool;
    # Rotation sensitivity multiplier (1.0 = default).
    sensitivity @5 :Float32;
}

struct DigitalCrownEvent {
    action @0 :CrownAction;
    # Rotation delta in radians (positive = clockwise).
    delta @1 :Float32;
    # Rotation velocity in radians per second.
    velocity @2 :Float32;
    timestamp @3 :T.Timestamp;
}

enum CrownAction {
    unknown @0;       # Backend could not determine
    rotate @1;
    press @2;
    doublePress @3;
    longPress @4;
    custom @5;
}

# ── Cabin Attention (Car) ─────────────────────────────────────

struct CabinAttentionInfo {
    # Number of monitoring cameras.
    cameras @0 :UInt32;
    driverMonitoring @1 :Bool;
    passengerDetection @2 :Bool;
    # Whether the system detects child presence in rear seats.
    childPresence @3 :Bool;
    # Whether the system detects driver distraction.
    distraction @4 :Bool;
    # Whether the system detects driver drowsiness.
    drowsiness @5 :Bool;
    # Whether the system tracks driver gaze direction.
    gaze @6 :Bool;
}

struct CabinAttentionEvent {
    kind @0 :AttentionKind;
    # Subject identifier (e.g., "driver", "passenger-1", "child-rear").
    subject @1 :Text;
    # Observed state (e.g., "alert", "distracted", "drowsy").
    state @2 :Text;
    confidence @3 :Float32;
    timestamp @4 :T.Timestamp;
    extensions @5 :T.StringMap; # open; backend-declared keys
}

enum AttentionKind {
    unknown @0;       # Backend could not determine
    driver @1;
    passenger @2;
    child @3;
    pet @4;
    custom @5;
}

# ── Haptic Direction (spatial haptics) ────────────────────────

struct HapticDirection {
    # Direction in radians (0 = forward, pi/2 = right).
    azimuth @0 :Float32;
    # Elevation in radians (0 = level, pi/2 = up).
    elevation @1 :Float32;
    # Distance from center (0 = center, 1 = edge of haptic area).
    distance @2 :Float32;
    # Intensity (0.0-1.0).
    intensity @3 :Float32;
}

# Explicit amplitude point with timestamp. Use instead of
# HapticWaveform.amplitudeEnvelope when precise timing is needed.
struct AmplitudePoint {
    # Time offset from start of the waveform.
    time @0 :T.Duration;
    # Amplitude value (0.0-1.0).
    amplitude @1 :Float32;
}

# ── Input Capability Enumeration ──────────────────────────────

# Typed capability flags for input devices. Replaces the bare
# Text convention in InputDeviceFilter.requireCapabilities.
enum InputCapability {
    unknown @0;       # Backend could not determine
    keyboard @1;
    mouse @2;
    touchpad @3;
    touchscreen @4;
    gamepad @5;
    joystick @6;
    stylus @7;
    eyeTracker @8;
    voiceInput @9;
    gesture @10;
    brainInput @11;
    haptics @12;
    spatialInput @13;
    digitalCrown @14;
    cabinAttention @15;
    other @16;
    custom @17;
}

# ── Input Event Subscription (Audit-9) ────────────────────────────
# Typed event subscription for input events.
#
# ── THE MODALITY RULE (R1) ───────────────────────────────────────────
# This union is CLOSED only to the modalities the contract knows today:
# keyboard and pointer (the two every OS has), plus the extended
# modalities modelled below. The future does not wait for an ordinal:
# anything not yet invented rides in `custom @N :Data`, and a consumer
# that does not recognise it skips it (ai.capnp:43-47) rather than
# failing. A keyboard and a pointer MUST be expressible; a brain
# interface and a future modality are equally expressible with no
# schema change. That is the whole test.
struct InputEvent {
    union {
        keyboard @0 :KeyboardEvent;
        pointer @1 :PointerEvent;
        eyeTracking @2 :EyeTrackingEvent;
        brainInput @3 :BrainInputEvent;
        spatialInput @4 :SpatialInputEvent;
        digitalCrown @5 :DigitalCrownEvent;
        cabinAttention @6 :CabinAttentionEvent;
        custom @7 :Data;
    }
}

# One keystroke. `scancode` is the raw PS/2 set-1 make code (or USB HID
# usage code from a USB keyboard). `text` is the translated Unicode
# codepoint (empty for non-printable keys and modifier-only events).
# Modifiers reflect state at the time of the event.
#
# Both halves are carried because they are different facts: the scancode
# is what the hardware sent, the codepoint is what the active layout made
# of it. A consumer that re-decodes needs the scancode; one that types
# needs the text. Neither is derivable from the other without the layout.
struct KeyboardEvent {
    scancode @0 :UInt16;
    pressed @1 :Bool;
    text @2 :Text;
    modifiers @3 :T.ModifierState;
    deviceId @4 :T.DeviceId;
    metadata @5 :T.StringMap;
}

# One pointer event: motion, button state, and scroll. The two halves
# (absolute position, relative delta) are both carried because a touchpad
# reports deltas and a tablet reports absolutes, and a consumer cannot
# derive one from the other.
struct PointerEvent {
    deviceId @0 :T.DeviceId;
    # Absolute position in the surface's coordinate space, when the
    # device reports one (tablet, touchscreen). Zero when not reported.
    position @1 :T.Vec2i;
    hasPosition @2 :Bool;
    # Relative motion since the previous event (mouse, trackball).
    delta @3 :T.Vec2i;
    hasDelta @4 :Bool;
    # Buttons currently held; bit i = button i+1 (0 = none).
    buttons @5 :UInt32;
    # Scroll wheel / pan. (0,0) when no scroll occurred.
    scroll @6 :T.Vec2;
    modifiers @7 :T.ModifierState;
}

interface InputEventSubscription {
    pull @0 () -> (events :List(InputEvent));
    cancel @1 () -> T.VoidResult;
}

# ── Input Macro (Audit-10) ────────────────────────────────────────────────
# Mechanism to record and replay input event sequences.
struct InputMacroInfo {
    macroId @0 :UInt64;
    name @1 :Text;
    eventCount @2 :UInt32;
    duration @3 :T.Duration;
    createdAt @4 :T.Timestamp;
    lastPlayedAt @5 :T.Timestamp;
    playCount @6 :UInt32;
    extensions @7 :T.StringMap; # open; backend-declared keys
}

# ── Device Coordination (Audit-10) ──────────────────────────────────────
# Coordinate input across multiple devices for synchronized actions.
struct DeviceCoordination {
    # Devices involved in the coordination.
    deviceIds @0 :List(T.DeviceId);
    # Coordination mode.
    mode @1 :CoordinationMode;
    # Maximum time difference between devices for synchronization.
    syncTolerance @2 :T.Duration;
    # Whether to synchronize haptics across devices.
    syncHaptics @3 :Bool;
    # Whether to synchronize LED/RGB indicators.
    syncIndicators @4 :Bool;
}

enum CoordinationMode {
    unknown @0;       # Backend could not determine
    independent @1;      # No coordination
    synchronized @2;     # Strictly synchronized actions
    masterSlave @3;       # One device leads, others follow
    collaborative @4;     # Devices contribute to a shared state
}

# ── Gesture Learning Session (Audit-10) ──────────────────────────────────
# Session for teaching custom gestures to the system.

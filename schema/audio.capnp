@0xa1b2c3d4e5f60010;
# SPDX-License-Identifier: Busl-1.1

using T = import "types.capnp";
using C = import "capability.capnp";
using import "capability.capnp".Capability;

# ═══════════════════════════════════════════════════════════════════════
# Audio - volume, devices, streams, focus, spatial, codecs, routing,
#         effects, presets, and accessibility.
#
# Improvements beyond the original schema (audit_analysis.md):
#   - All UInt64 stream/focus IDs -> T.AudioStreamId, T.AudioFocusId
#   - All UInt64 timeouts -> T.Duration
#   - T.Pagination on listDevices/listStreams/listCodecs
#   - cancel() on every subscription interface
#   - T.Error in failure paths
#
# 2026-10-10 integration pass:
#   - FocusEvent -> AudioFocusEvent, HealthStatus -> AudioHealth: three
#     files each declared those names for different concepts.
#     compositor.capnp's surface focus event is SurfaceFocusEvent and the
#     canonical health struct is diagnostics.capnp's HealthStatus.
#   - Every subscription's `pull` is bounded by `maxEvents`, and the
#     convenience `pull*` methods on the root forward the bound. A device
#     arrival burst used to be able to flood one message.
#   - codec :Text -> T.CodecId typed
#   - custom/other variants on all enums
#   - H2: the recording and microphone consent shapes are deleted; both
#     surfaces ask for the tree's canonical approval (capability.capnp)
#     and receive the canonical `AuditEntry` receipt
#   - SpatialProfile has typed ChannelMode
#   - DuckPolicy gained duckKind union
#
# Audit-7 enhancements (zero-cost, info-density):
#   - AudioEffect: parametric EQ, reverb, compressor, limiter, etc.
#   - AudioPreset: user-facing audio profiles (flat, bass boost, etc.)
#   - GlobalDuckPolicy: system-wide duck for incoming calls
#   - AudioStream enhancements (bufferSize, underrunCount)
#   - LoudnessEnhancer for accessibility
#   - AudioMetering for real-time level monitoring
# ═══════════════════════════════════════════════════════════════════════

interface Audio {
    # -- Core --
    getState @0 () -> (state :AudioState);
    # Read the whole audio system's current state (devices, streams, focus) in one snapshot.

    listDevices @1 (pagination :T.Pagination) -> (devices :List(AudioDevice), total :UInt32);
    # List audio devices (inputs and outputs), paginated.
    listStreams @2 (pagination :T.Pagination) -> (streams :List(AudioStream), total :UInt32);
    # List active audio streams, paginated.

    setVolume @3 (device :T.AudioDeviceId, volume :Float32) -> T.VoidResult;
    # Set an output device's volume. 0.0 is silent, 1.0 is full; the backend may allow going above 1.0.
    setMute @4 (device :T.AudioDeviceId, mute :Bool) -> T.VoidResult;
    # Mute (true) or unmute (false) an output device without changing its volume level.
    setStreamVolume @5 (streamId :T.AudioStreamId, volume :Float32) -> T.VoidResult;
    # Set one stream's volume, independent of its device volume.
    setStreamMute @6 (streamId :T.AudioStreamId, mute :Bool) -> T.VoidResult;
    # Mute or unmute one stream without changing its volume level.

    # -- Device lifecycle --
    enableDevice @7 (device :T.AudioDeviceId) -> T.VoidResult;
    # Enable a disabled audio device so it can be used again.
    disableDevice @8 (device :T.AudioDeviceId) -> T.VoidResult;
    # Disable an audio device. Playback through it stops until it is re-enabled.

    # -- Subscriptions --
    subscribeState @9 () -> (subscription :AudioStateSubscription);
    # Stream whole-system audio state snapshots. Pull with pullState; end with cancelState.
    pullState @10 (subscription :AudioStateSubscription, maxEvents :UInt32)
                 -> (state :AudioState);
    # Read the latest audio state from a state subscription. This is a snapshot, not a delta.
    cancelState @11 (subscription :AudioStateSubscription) -> T.VoidResult;
    # End a state subscription from subscribeState.

    subscribeDevices @12 () -> (subscription :DevicesSubscription);
    # Stream audio device changes (plugged, removed, default changed). Pull with pullDevices; end with cancelDevices.
    pullDevices @13 (subscription :DevicesSubscription, maxEvents :UInt32)
                   -> (devices :List(AudioDevice));
    # Read the current device list from a device subscription after a change.
    cancelDevices @14 (subscription :DevicesSubscription) -> T.VoidResult;
    # End a device subscription from subscribeDevices.

    subscribeStreams @15 () -> (subscription :StreamsSubscription);
    # Stream audio stream changes (opened, closed, volume). Pull with pullStreams; end with cancelStreams.
    pullStreams @16 (subscription :StreamsSubscription, maxEvents :UInt32)
                    -> (streams :List(AudioStream));
    # Read the current stream list from a stream subscription after a change.
    cancelStreams @17 (subscription :StreamsSubscription) -> T.VoidResult;
    # End a stream subscription from subscribeStreams.

    # -- Focus / priority --
    requestFocus @18 (request :FocusRequest) -> (focusId :T.AudioFocusId);
    # Ask for audio focus (for a call or an announcement); the returned id releases it. Other apps may duck or pause while you hold focus.
    releaseFocus @19 (focusId :T.AudioFocusId) -> T.VoidResult;
    # Give up audio focus previously obtained with requestFocus.
    subscribeFocus @20 () -> (subscription :FocusSubscription);
    # Stream audio-focus events (gained, lost, ducked). Pull with pullFocus; end with cancelFocus.
    pullFocus @21 (subscription :FocusSubscription, maxEvents :UInt32)
                  -> (events :List(AudioFocusEvent));
    # Read pending audio-focus events from a focus subscription, up to maxEvents.
    cancelFocus @22 (subscription :FocusSubscription) -> T.VoidResult;
    # End a focus subscription from subscribeFocus.

    # -- Spatial --
    setStreamPosition @23 (streamId :T.AudioStreamId, position :SpatialPosition) -> T.VoidResult;
    # Place a stream in 3D space for spatial audio rendering.
    setListenerPosition @24 (listener :SpatialPosition) -> T.VoidResult;
    # Place the listener (the user) in 3D space. Pairs with setStreamPosition.
    setStreamSpatialProfile @25 (streamId :T.AudioStreamId, profile :SpatialProfile) -> T.VoidResult;
    # Apply a named spatial profile (headphone, speaker, HRTF rendering) to a stream.

    # -- Recording --
    # H2: the canonical approval primitive, not a second consent flow.
    # The request is the tree's canonical `ApprovalRequest`; the result
    # is the canonical `Approval` reference — a reference, a bounded
    # pull and a cancel. The decision arrives on it, the grant is an
    # ordinary `Capability`, and the receipt is the canonical
    # `AuditEntry`.
    #
    # The recording-specific context travels in
    # `ApprovalRequest.metadata`:
    #   "appId"       the requesting application (T.AppId, as text)
    #   "purpose"     the user-visible purpose string
    #   "dataTypes"   comma-separated recordable data types (see the
    #                 recordable-data-type conformance tokens below)
    #   "perSession"  "true" when the grant must die with the session
    # The request's `target` names what the grant covers (for example
    # "audio/recording"); the provider resolves it.
    recordConsent @26 (request :C.ApprovalRequest) -> (approval :C.Approval);
    # Record a user's consent decision for recording, via the canonical approval flow. The returned Approval carries the decision; do not record on a guess.
    declareRecordingPolicy @27 (policy :RecordingPolicy) -> T.VoidResult;
    # Declare this app's recording policy (what it records and why) before recording, so honest indicators can be shown.

    # -- Codecs --
    listCodecs @28 (pagination :T.Pagination) -> (codecs :List(AudioCodec), totalCount :UInt32);
    # List audio codecs the backend supports, paginated.
    negotiateCodec @29 (streamId :T.AudioStreamId, codec :T.CodecId) -> (result :NegotiationResult);
    # Agree on a codec for a stream before sending audio in an unagreed format. The result says which codec won, or why not.
    subscribeCodecs @30 () -> (subscription :CodecSubscription);
    # Stream codec availability changes. Pull with pullCodecs; end with cancelCodecs.
    pullCodecs @31 (subscription :CodecSubscription, maxEvents :UInt32)
                   -> (codecs :List(AudioCodec));
    # Read the current codec list from a codec subscription after a change.
    cancelCodecs @32 (subscription :CodecSubscription) -> T.VoidResult;
    # End a codec subscription from subscribeCodecs.

    # -- Routing --
    setRoute @33 (streamId :T.AudioStreamId, route :AudioRoute) -> T.VoidResult;
    # Route a stream to a specific output route (device, Bluetooth, and so on).
    duckOnCall @34 (streamId :T.AudioStreamId, policy :DuckPolicy) -> T.VoidResult;
    # Set how much other audio ducks (lowers) while a call is active, per the given policy.

    # -- Audit-7: Effects --
    listEffects @35 (pagination :T.Pagination) -> (effects :List(AudioEffect), totalCount :UInt32);
    # List effects (EQ, reverb, noise suppression) available on a stream, paginated.
    addEffect @36 (streamId :T.AudioStreamId, effect :AudioEffect) -> (effectId :UInt32);
    # Attach an effect to a stream. The returned effect id removes or tweaks it.
    removeEffect @37 (effectId :UInt32) -> T.VoidResult;
    # Detach an effect from a stream by id. The stream keeps playing without it.
    setEffectEnabled @38 (effectId :UInt32, enabled :Bool) -> T.VoidResult;
    # Enable or disable one attached effect without removing it.
    setEffectParameter @39 (effectId :UInt32, param :EffectParameter) -> T.VoidResult;
    # Change one parameter (such as frequency or gain) of an attached effect.

    # -- Audit-7: Presets --
    listPresets @40 (pagination :T.Pagination) -> (presets :List(AudioPreset), totalCount :UInt32);
    # List saved effect presets, paginated.
    applyPreset @41 (presetId :Text) -> T.VoidResult;
    # Apply a saved preset by id to the current stream or device chain.
    saveCustomPreset @42 (preset :AudioPreset) -> (presetId :Text);
    # Save the current settings as a named preset. The returned id is what applyPreset takes.
    deleteCustomPreset @43 (presetId :Text) -> T.VoidResult;
    # Delete a saved custom preset by id.

    # -- Audit-7: Global Duck --
    setGlobalDuckPolicy @44 (policy :GlobalDuckPolicy) -> T.VoidResult;
    # Set the system-wide ducking policy: how much everything lowers during calls and alerts.
    getGlobalDuckPolicy @45 () -> (policy :GlobalDuckPolicy);
    # Read the system-wide ducking policy.

    # -- Audit-7: Metering --
    getStreamMetering @46 (streamId :T.AudioStreamId) -> (meter :AudioMetering);
    # Read live level meters (peak and RMS) for one stream.
    getDeviceMetering @47 (device :T.AudioDeviceId) -> (meter :AudioMetering);
    # Read live level meters for one device.

    # -- Audit-8: Audio session coordination --
    createSession @48 (request :AudioSessionRequest) -> (sessionId :Text);
    # Create a coordinated audio session (such as a call) that apps can join. The returned id names it.
    joinSession @49 (sessionId :Text, appId :T.AppId) -> T.VoidResult;
    # Join an audio session as an app, so your streams follow the session's routing and focus.
    leaveSession @50 (sessionId :Text, appId :T.AppId) -> T.VoidResult;
    # Leave an audio session. Your streams stop following it; the session itself continues.
    getSession @51 (sessionId :Text) -> (session :AudioSession);
    # Read one audio session's state by id.
    listSessions @52 (pagination :T.Pagination) -> (sessions :List(AudioSession), total :UInt32);
    # List audio sessions, paginated.
    setSessionRouting @53 (sessionId :Text, routing :CrossDeviceRouting) -> T.VoidResult;
    # Choose how a session's audio is routed across devices.

    # -- Audit-9: Typed transport query --
    getAudioTransport @54 (device :T.AudioDeviceId) -> (transport :Text);
    # Read the transport (wired, Bluetooth, network) currently used by a device.

    # -- Audit-9: Typed channel layouts --
    listChannelLayouts @55 (device :T.AudioDeviceId) -> (layouts :List(ChannelLayout));
    # List channel layouts (mono, stereo, 5.1 and so on) a device supports.

    # -- Audit-9: Per-role duck levels --
    setPerRoleDuckLevels @56 (levels :List(PerRoleDuckLevel)) -> T.VoidResult;
    # Set ducking levels per audio role (media, alerts, calls and so on).
    getPerRoleDuckLevels @57 () -> (levels :List(PerRoleDuckLevel));
    # Read the per-role ducking levels.

    # -- Audit-9: HRTF data management --
    setHrtfData @58 (streamId :T.AudioStreamId, hrtf :HrtfData) -> T.VoidResult;
    # Upload head-related transfer function data for personalized spatial audio on a stream.
    getHrtfData @59 (streamId :T.AudioStreamId) -> (hrtf :HrtfData);
    # Read the HRTF data currently applied to a stream, if any.

    # ═══════════════════════════════════════════════════════════════════
    # Audit-10: Timeless OS Audio Features
    #
    # System-level audio services: sound events, monitoring, privacy,
    # safety, analysis, routing intelligence, transport abstraction.
    # These are OS contracts, not application features.
    # ═══════════════════════════════════════════════════════════════════

    # -- Sound Events (system sounds, clicks, alerts) --
    playSoundEvent @60 (event :SoundEvent) -> (handle :UInt64);
    # Play a system sound (click, alert, shutter and so on). The returned handle stops it early via stopSoundEvent.
    stopSoundEvent @61 (handle :UInt64) -> T.VoidResult;
    # Stop a playing sound event by its handle.
    setSoundEventVolume @62 (category :SoundCategory, volume :Float32) -> T.VoidResult;
    # Set the volume of a whole category of system sounds.
    getSoundEventVolume @63 (category :SoundCategory) -> (volume :Float32);
    # Read the volume set for a category of system sounds.
    listSoundEvents @64 (pagination :T.Pagination) -> (events :List(SoundEventDef), total :UInt32);
    # List the system sound events available, paginated.
    loadSoundTheme @65 (themeId :Text) -> T.VoidResult;
    # Load a named sound theme, changing all system sounds at once.
    getActiveSoundTheme @66 () -> (themeId :Text);
    # Read which sound theme is currently active.

    # -- Audio Analysis (real-time monitoring) --
    getStreamAnalysis @67 (streamId :T.AudioStreamId) -> (analysis :AudioAnalysis);
    # Read real-time analysis (spectrum, loudness) of one stream.
    getDeviceAnalysis @68 (device :T.AudioDeviceId) -> (analysis :AudioAnalysis);
    # Read real-time analysis of a device's mixed output.
    subscribeAnalysis @69 (streamId :T.AudioStreamId) -> (subscription :AnalysisSubscription);
    # Stream analysis updates for one stream. Pull with pullAnalysis; end with cancelAnalysis.
    pullAnalysis @70 (subscription :AnalysisSubscription, maxEvents :UInt32)
                     -> (analysis :AudioAnalysis);
    # Read the latest analysis from an analysis subscription.
    cancelAnalysis @71 (subscription :AnalysisSubscription) -> T.VoidResult;
    # End an analysis subscription from subscribeAnalysis.

    # -- Privacy Controls (microphone firewall) --
    getMicAccess @72 (appId :T.AppId) -> (access :MicAccess);
    # Read whether an app currently may use the microphone, and under what grant.
    # H2: the canonical approval primitive, not a second decision shape.
    # The request is the tree's canonical `ApprovalRequest`; the result
    # is the canonical `Approval` reference, and the decision arrives on
    # it as the canonical `ApprovalOutcome` with the canonical
    # `AuditEntry` receipt.
    #
    # The microphone-specific context travels in
    # `ApprovalRequest.metadata`:
    #   "appId"          the requesting application
    #   "sources"        comma-separated mic source types (see the
    #                    mic-source conformance tokens below)
    #   "purpose"        the user-visible purpose string
    #   "foregroundOnly" "true" when the grant must die with the app
    #   "duration"       the requested lifetime (T.Duration, as text)
    requestMicAccess @73 (request :C.ApprovalRequest) -> (approval :C.Approval);
    # Ask the user for microphone access for an app, via the canonical approval flow. The returned Approval carries the decision; no mic until granted.
    revokeMicAccess @74 (appId :T.AppId) -> T.VoidResult;
    # Revoke an app's microphone access immediately. The app loses the mic until it asks again.
    listMicAccess @75 () -> (access :List(MicAccessEntry));
    # List every app's microphone-access state.
    setMicPolicy @76 (policy :MicPolicy) -> T.VoidResult;
    # Set the system microphone policy (ask-always, allow-list, deny-all and so on).
    getMicPolicy @77 () -> (policy :MicPolicy);
    # Read the system microphone policy.

    # -- Safety Limits (hearing protection) --
    setLoudnessLimit @78 (limit :LoudnessLimit) -> T.VoidResult;
    # Set hearing-protection loudness limits (maximum level and duration) enforced on outputs.
    getLoudnessLimit @79 () -> (limit :LoudnessLimit);
    # Read the current loudness limits.
    getLoudnessHistory @80 (duration :T.Duration) -> (history :LoudnessHistory);
    # Read measured loudness over a recent duration, for hearing-safety checks.
    setSafetyMode @81 (mode :SafetyMode) -> T.VoidResult;
    # Set the hearing-safety mode: how strict loudness enforcement is.
    getSafetyMode @82 () -> (mode :SafetyMode);
    # Read the current hearing-safety mode.

    # -- Audio Routing Intelligence --
    suggestRoute @83 (streamId :T.AudioStreamId, context :RoutingContext) -> (suggestion :AudioRoute);
    # Ask where a stream should be routed given a context. Returns a suggestion; apply it with setRoute if you agree.
    getRoutingRules @84 () -> (rules :List(RoutingRule));
    # List the automatic routing rules currently configured.
    setRoutingRules @85 (rules :List(RoutingRule)) -> T.VoidResult;
    # Replace the automatic routing rules with the given list.
    getActiveRoutes @86 () -> (routes :List(ActiveRoute));
    # List the routes currently in effect for streams.

    # -- Transport Abstraction --
    listTransports @87 () -> (transports :List(AudioTransportInfo));
    # List the audio transports (wired, Bluetooth, network and so on) the backend knows.
    getTransportInfo @88 (transport :Text) -> (info :AudioTransportInfo);
    # Read details of one transport by name.
    setTransportPriorities @89 (priorities :List(TransportPriority)) -> T.VoidResult;
    # Set the priority order in which transports are chosen.

    # -- Device Health & Hot-Plug --
    getDeviceHealth @90 (device :T.AudioDeviceId) -> (health :DeviceHealth);
    # Read one device's health (errors, dropouts, battery where applicable).
    subscribeDeviceHealth @91 () -> (subscription :DeviceHealthSubscription);
    # Stream device-health events (unplugged, errors, recovered). Pull with pullDeviceHealth; end with cancelDeviceHealth.
    pullDeviceHealth @92 (subscription :DeviceHealthSubscription, maxEvents :UInt32)
                        -> (events :List(DeviceHealthEvent));
    # Read pending device-health events from a health subscription, up to maxEvents.
    cancelDeviceHealth @93 (subscription :DeviceHealthSubscription) -> T.VoidResult;
    # End a device-health subscription from subscribeDeviceHealth.

    # -- Multi-Zone Audio (spatial zones) --
    createAudioZone @94 (request :AudioZoneRequest) -> (zoneId :Text);
    # Create a spatial audio zone with its own routing and volume. The returned id names it.
    removeAudioZone @95 (zoneId :Text) -> T.VoidResult;
    # Delete an audio zone by id. Streams in it fall back to the default route.
    listAudioZones @96 () -> (zones :List(AudioZone));
    # List audio zones.
    setZoneRoute @97 (zoneId :Text, route :AudioRoute) -> T.VoidResult;
    # Set which route an audio zone's sound goes to.
    setZoneVolume @98 (zoneId :Text, volume :Float32) -> T.VoidResult;
    # Set an audio zone's volume, independent of stream and device volume.

    # -- Driver framework entry point --
    # An audio driver is a capability acquired once. Everything the
    # provider can do — set the system volume, route a stream, mute the
    # device, revoke another app's microphone access, disable hearing
    # protection — is reachable by anyone merely holding this `Audio`
    # reference, which is why it was never safe to hand out. Gating the
    # whole privileged surface behind one accessor follows ai.capnp:578-
    # 584: ungated discovery above stays open so a caller can learn what
    # exists before it holds any authority.
    # Returns the provider directly, exactly as ai.capnp:578-584 does. A
    # backend that refuses the capability fails the call; there is no
    # per-method token and no wrapper to hold a second authority for the
    # same outcome.
    openDriver @99 (authority :Capability) -> (provider :AudioProvider);
    # Acquire the audio driver provider. Presenting the capability IS the authority; the provider can change volumes, routes and mic access, so only open it for trusted drivers.
}

interface AudioStateSubscription {
    # Bounded by the caller, so a state flip-flop (a volume slider dragged
    # while a device connects) cannot flood one message. ai.capnp's own
    # `AISubscription.pull (maxEvents)` discipline.
    pull @0 (maxEvents :UInt32) -> (state :AudioState);
    cancel @1 () -> T.VoidResult;
}
interface DevicesSubscription {
    # The caller states how many it will take, so a device arrival burst or a
    # focus flip-flop cannot flood one message (ai.capnp's own
    # `AISubscription.pull (maxEvents)` discipline). An unstated bound used to
    # let a producer outrun its consumer.
    pull @0 (maxEvents :UInt32) -> (devices :List(AudioDevice));
    cancel @1 () -> T.VoidResult;
}
interface StreamsSubscription {
    # The caller states how many it will take, so a device arrival burst or a
    # focus flip-flop cannot flood one message (ai.capnp's own
    # `AISubscription.pull (maxEvents)` discipline). An unstated bound used to
    # let a producer outrun its consumer.
    pull @0 (maxEvents :UInt32) -> (streams :List(AudioStream));
    cancel @1 () -> T.VoidResult;
}
interface FocusSubscription {
    # The caller states how many it will take, so a device arrival burst or a
    # focus flip-flop cannot flood one message (ai.capnp's own
    # `AISubscription.pull (maxEvents)` discipline). An unstated bound used to
    # let a producer outrun its consumer.
    pull @0 (maxEvents :UInt32) -> (events :List(AudioFocusEvent));
    cancel @1 () -> T.VoidResult;
}
interface CodecSubscription {
    # The caller states how many it will take, so a device arrival burst or a
    # focus flip-flop cannot flood one message (ai.capnp's own
    # `AISubscription.pull (maxEvents)` discipline). An unstated bound used to
    # let a producer outrun its consumer.
    pull @0 (maxEvents :UInt32) -> (codecs :List(AudioCodec));
    cancel @1 () -> T.VoidResult;
}

struct AudioState {
    version @0 :T.Version;
    volume @1 :Float32;
    mute @2 :Bool;
    defaultOutput @3 :T.AudioDeviceId;
    defaultInput @4 :T.AudioDeviceId;
    balance @5 :Float32;
    focusHolder @6 :T.AppId;
    duckOnOther @7 :Bool;
    currentRoute @8 :Text;
    # Time at which this snapshot was generated.
    capturedAt @9 :T.Timestamp;
    # Audit-7: active preset ID (null = no preset).
    activePreset @10 :Text;
    # Audit-7: global duck policy in effect.
    globalDuck @11 :GlobalDuckPolicy;
    extensions @12 :T.StringMap; # open; backend-declared keys
}

struct AudioDevice {
    id @0 :T.AudioDeviceId;
    name @1 :Text;
    description @2 :Text;
    type @3 :AudioDeviceType;
    volume @4 :Float32;
    mute @5 :Bool;
    card @6 :Text;
    profile @7 :Text;
    capabilities @8 :List(Text);
    sampleRates @9 :T.DataHandle;
    channelLayouts @10 :List(Text);
    builtinMic @11 :Bool;
    isEchoCanceller @12 :Bool;
    inputLatency @13 :T.Duration;
    outputLatency @14 :T.Duration;
    # Backend-decided transport (usb, pcm, bluetooth-a2dp, etc.).
    transport @15 :Text;
    # Whether device is currently the default for its direction.
    isDefault @16 :Bool;
    # Last successful activity timestamp.
    lastActiveAt @17 :T.Timestamp;
    # Whether this device is currently plugged in / connected.
    pluggedIn @18 :Bool;
    # Audit-7: supported audio effects on this device.
    supportedEffects @19 :List(Text);
    extensions @20 :T.StringMap; # open; backend-declared keys
}

enum AudioDeviceType {
    unknown @0;       # Backend could not determine
    sink @1;
    source @2;
    server @3;
    custom @4;
}

struct AudioStream {
    id @0 :T.AudioStreamId;
    device @1 :T.AudioDeviceId;
    type @2 :AudioStreamType;
    role @3 :StreamRole;
    name @4 :Text;
    volume @5 :Float32;
    mute @6 :Bool;
    format @7 :AudioFormat;
    sampleRate @8 :UInt32;
    channels @9 :UInt32;
    targetLatency @10 :T.Duration;
    priority @11 :Int8;
    suppressed @12 :Bool;
    owner @13 :T.AppId;
    startedAt @14 :T.Timestamp;
    # Open container media type (e.g. "audio/ogg") — see the codec note above.
    containerFormat @15 :T.MimeType;
    # Audit-7 additions:
    # Buffer size in bytes.
    bufferSize @16 :UInt32;
    # Number of underruns since stream started.
    underrunCount @17 :UInt32;
    # Number of overruns since stream started.
    overrunCount @18 :UInt32;
    # Whether the stream is currently being recorded (input streams).
    recording @19 :Bool;
    # Current metering level (0.0 - 1.0).
    meterLevel @20 :Float32;
    extensions @21 :T.StringMap; # open; backend-declared keys
}

enum AudioStreamType {
    unknown @0;       # Backend could not determine
    output @1;
    input @2;
    effect @3;
    monitor @4;
    communication @5;
    accessibility @6;
    custom @7;
}

# What the stream is FOR. Not a set of stream *flags*: `duckable`
# (removed) is the same decision as FocusRequest.duckable, and
# `emergency` (removed) is a lifecycle flag, not a usage — each was a
# second authority for a fact the contract already carries somewhere
# else, and two authorities that can disagree is the failure
# DESIGN_PRINCIPLES.md:394 exists to prevent.
enum StreamRole {
    unknown @0;       # Backend could not determine
    media @1;
    music @2;
    movie @3;
    game @4;
    voiceCall @5;
    navigation @6;
    notification @7;
    alarm @8;
    ringtone @9;
    accessibility @10;
    system @11;
    custom @12;
}

# ── Sample format ──────────────────────────────────────────────────────
# T.PcmFormat (types.capnp:1732) is the one PCM vocabulary in the
# protocol: rate, channels, bits, float/int, endianness, signedness.
#
# The local 19-value AudioSampleFormat modelled the same quantity while
# encoding endianness TWICE — once in the enum (s16LE @1) and once in a
# sibling Bool (littleEndian @1) with no rule for which wins when they
# disagree — omitted isUnsigned entirely, and had no analogue for
# s24Pack. Two models of one fact, disagreeing, in one file.
struct AudioFormat {
    sampleFormat @0 :T.AudioSampleFormat;
    channelLayout @1 :ChannelLayout;
    bitRate @2 :UInt32;
    extensions @3 :T.StringMap; # open; backend-declared keys
}

struct FocusRequest {
    streamId @0 :T.AudioStreamId;
    role @1 :StreamRole;
    duckable @2 :Bool = true;
    transient @3 :Bool = false;
    reason @4 :Text;
    # Whether this request can survive app restart.
    persistent @5 :Bool = false;
    # Application id requesting focus.
    appId @6 :T.AppId;
    extensions @7 :T.StringMap; # open; backend-declared keys
}

struct AudioFocusEvent {
    timestamp @0 :T.Timestamp;
    union {
        granted @1 :FocusGrant;
        lost @2 :FocusLoss;
        duckRequested @3 :DuckRequest;
        focusChanged @4 :FocusChange;
        focusExpired @5 :T.AudioFocusId;
        custom @6 :Data;
    }
}

struct FocusGrant {
    focusId @0 :T.AudioFocusId;
    streamId @1 :T.AudioStreamId;
    role @2 :StreamRole;
    appId @3 :T.AppId;
}

struct FocusLoss {
    focusId @0 :T.AudioFocusId;
    reason @1 :Text;
    suggestedRetry @2 :T.Duration;
    losingAppId @3 :T.AppId;
    extensions @4 :T.StringMap; # open; backend-declared keys
}

struct DuckRequest {
    focusId @0 :T.AudioFocusId;
    targetGain @1 :Float32;
    # How long until duck should begin.
    gracePeriod @2 :T.Duration;
}

struct FocusChange {
    focusId @0 :T.AudioFocusId;
    previousHolder @1 :T.AppId;
    newHolder @2 :T.AppId;
}

struct SpatialPosition {
    x @0 :Float32;
    y @1 :Float32;
    z @2 :Float32;
    # Optional: time at which this position was sampled.
    sampledAt @3 :T.Timestamp;
}

struct SpatialProfile {
    threeD @0 :Bool;
    hrtf @1 :Text;
    channelMap @2 :List(Text);
    maxDistance @3 :Float32;
    rolloff @4 :Float32;
    # Channel strategy.
    mode @5 :ChannelMode;
    extensions @6 :T.StringMap; # open; backend-declared keys
}

enum ChannelMode {
    unknown @0;       # Backend could not determine
    automatic @1;
    forced @2;
    mono @3;
    stereo @4;
    binaural @5;
    surround51 @6;   # was: surround_5_1
    surround71 @7;   # was: surround_7_1
    ambisonic @8;
    custom @9;
}

struct RecordingPolicy {
    appId @0 :T.AppId;
    foregroundOnly @1 :Bool;
    showIndicator @2 :Bool;
    allowBiometric @3 :Bool;
    # Whether persisted recordings are encrypted at rest.
    encrypt @4 :Bool;
    # Storage quota for persisted recordings.
    storageQuotaBytes @5 :UInt64;
}

# ── Audio Effect ──────────────────────────────────────────────────────
# Audit-7 addition: parametric audio effects. Apps can apply EQ,
# reverb, compressor, limiter, and other effects to streams. Effects
# are parameterized and can be toggled on/off.
struct AudioEffect {
    id @0 :UInt32;
    type @1 :AudioEffectType;
    name @2 :Text;
    enabled @3 :Bool;
    # Effect-specific parameters.
    parameters @4 :List(EffectParameter);
    # Which stream this effect is applied to.
    streamId @5 :T.AudioStreamId;
    # Processing order (lower = earlier in chain).
    order @6 :UInt32;
    extensions @7 :T.StringMap; # open; backend-declared keys
}

enum AudioEffectType {
    unknown @0;       # Backend could not determine
    equalizer @1;
    bassBoost @2;
    virtualizer @3;
    reverb @4;
    chamberReverb @5;
    largeRoomReverb @6;
    compressor @7;
    limiter @8;
    noiseSuppressor @9;
    agc @10;
    loudnessEnhancer @11;
    downmix @12;
    volumeShaper @13;
    crossover @14;
    delay @15;
    custom @16;
}

struct EffectParameter {
    name @0 :Text;
    value @1 :EffectParameterValue;
    # Minimum value (for UI sliders).
    minValue @2 :Float32;
    # Maximum value (for UI sliders).
    maxValue @3 :Float32;
    extensions @4 :T.StringMap; # open; backend-declared keys
}

struct EffectParameterValue {
    union {
        float @0 :Float32;
        integer @1 :Int32;
        boolean @2 :Bool;
        text @3 :Text;
        custom @4 :Data;
    }
}

# ── Audio Preset ──────────────────────────────────────────────────────
# Audit-7 addition: user-facing audio profiles. Presets bundle a set
# of effect parameters for common use cases (flat, bass boost, vocal,
# cinematic, gaming). Users select a preset; the system applies all
# effects in the preset.
struct AudioPreset {
    id @0 :Text;
    name @1 :Text;
    description @2 :Text;
    # Whether this is a built-in preset (not user-created).
    builtin @3 :Bool;
    # Effects in this preset.
    effects @4 :List(AudioEffect);
    # Volume adjustment (relative to current volume).
    volumeAdjust @5 :Float32;
    # Spatial profile override (null = no change).
    spatialProfile @6 :SpatialProfile;
    # Category for UI grouping.
    category @7 :PresetCategory;
    extensions @8 :T.StringMap; # open; backend-declared keys
}

enum PresetCategory {
    unknown @0;       # Backend could not determine
    flat @1;
    bassBoost @2;
    vocal @3;
    cinematic @4;
    gaming @5;
    podcast @6;
    classical @7;
    electronic @8;
    jazz @9;
    rock @10;
    custom @11;
}

# ── Global Duck Policy ────────────────────────────────────────────────
# Audit-7 addition: system-wide duck for incoming calls. When a voice
# call arrives, all media streams are ducked according to this policy.
# Per-stream duck (DuckPolicy) still applies on top.
struct GlobalDuckPolicy {
    enabled @0 :Bool;
    # Target gain for all duckable streams during a call.
    targetGain @1 :Float32;
    # How long until duck takes effect after call arrives.
    gracePeriod @2 :T.Duration;
    # Fade-in duration.
    fadeIn @3 :T.Duration;
    # Fade-out duration.
    fadeOut @4 :T.Duration;
    # Whether to pause streams that are too quiet to duck.
    pauseBelowThreshold @5 :Bool;
    # Gain threshold below which streams are paused.
    pauseThreshold @6 :Float32;
    # Roles that are never ducked.
    exemptRoles @7 :List(StreamRole);
}

# ── Audio Metering ────────────────────────────────────────────────────
# Audit-7 addition: real-time level monitoring. Apps and accessibility
# tools use metering to display volume levels, detect silence, or
# trigger visual feedback.
struct AudioMetering {
    # Current peak level (0.0 - 1.0).
    peakLevel @0 :Float32;
    # Current RMS level (0.0 - 1.0).
    rmsLevel @1 :Float32;
    # Whether the signal is below the noise floor.
    silence @2 :Bool;
    # Number of channels being metered.
    channelCount @3 :UInt32;
    # Per-channel peak levels.
    channelPeaks @4 :T.DataHandle;
    # Timestamp of this metering snapshot.
    sampledAt @5 :T.Timestamp;
    extensions @6 :T.StringMap; # open; backend-declared keys
}

# ── Codec ─────────────────────────────────────────────────────────────

# ── Codec and container ────────────────────────────────────────────────
# CodecFamily was a 32-value enum naming eleven vendor products
# (aptx = Qualcomm, ldac = Sony, mqa, dsd, wma, atrac ...) and it grew
# by three in Audit-7 alone — proof it is closed by release schedules,
# not by mathematics. AudioContainerFormat was 18 values of the same
# class. Both are now T.MimeType.
#
# The 2046 test, stated plainly: a codec invented next year must either
# add an ordinal to an eternal schema, or be reported as `custom @31` —
# a bare ordinal that carries no semantics — and every consumer doing
# `family == CodecFamily.opus` loses the comparison. The information was
# never in the enum anyway: T.MimeType plus AudioCodec's numeric
# sample-rate / bit-rate / channel fields is the same data, openly
# spelled (ai.capnp:24-26 does exactly this substitution).
#
# Cost, stated plainly: a consumer can no longer `switch (family)`. It
# could only switch over this decade's codecs anyway, and MIME subtype
# comparison is the same operation.
struct AudioCodec {
    id @0 :T.CodecId;
    # Open media type — e.g. "audio/opus", "audio/mp4", "audio/x-dsd".
    family @1 :T.MimeType;
    supportedSampleRates @2 :T.DataHandle;
    supportedBitRates @3 :T.DataHandle;
    supportedChannels @4 :UInt32;
    hw @5 :Bool;
    lowLatency @6 :Bool;
    # Open container media types — e.g. "audio/ogg", "video/mp4".
    supportedContainers @7 :List(T.MimeType);
    extensions @8 :T.StringMap; # open; backend-declared keys
}

struct AudioRoute {
    deviceIds @0 :List(T.AudioDeviceId);
    group @1 :Text;
    exclusive @2 :Bool = false;
    kickExisting @3 :Bool = false;
    # Whether routing should persist across restarts.
    persistent @4 :Bool;
    extensions @5 :T.StringMap; # open; backend-declared keys
}

struct DuckPolicy {
    targetGain @0 :Float32;
    fadeIn @1 :T.Duration;
    fadeOut @2 :T.Duration;
    onCancel @3 :DuckCancel;
    # Maximum number of seconds the duck may last.
    maxDuration @4 :T.Duration;
}

enum DuckCancel {
    unknown @0;       # Backend could not determine
    pauseAndResume @1;
    stop @2;
    continue @3;
    custom @4;
}

# -- Codec Negotiation Result --
# Returned by negotiateCodec to indicate whether the requested codec
# was accepted, rejected, or partially adapted.

struct NegotiationResult {
    union {
        # Codec fully accepted with the negotiated format parameters.
        accepted @0 :AudioFormat;
        # Codec rejected -- stream should use its default codec.
        rejected @1 :T.Error;
        # Codec accepted with modified format (e.g., lower sample rate).
        adapted @2 :AudioFormat;
        custom @3 :Data;
    }
}

# ── Audit-8: Audio Session Coordination ────────────────────────────────
# Multi-app audio session coordination. Tracks active audio sessions,
# their participants, and cross-device routing. Solves "two apps sharing
# a Bluetooth speaker" and "app handoff between audio output devices."
struct AudioSession {
    sessionId @0 :Text;
    name @1 :Text;
    participants @2 :List(AudioSessionParticipant);
    routing @3 :CrossDeviceRouting;
    createdAt @4 :T.Timestamp;
    active @5 :Bool;
    extensions @6 :T.StringMap; # open; backend-declared keys
}

struct AudioSessionParticipant {
    appId @0 :T.AppId;
    streamId @1 :T.AudioStreamId;
    role @2 :StreamRole;
    joinedAt @3 :T.Timestamp;
}

struct AudioSessionRequest {
    name @0 :Text;
    appId @1 :T.AppId;
    routing @2 :CrossDeviceRouting;
    extensions @3 :T.StringMap; # open; backend-declared keys
}

struct CrossDeviceRouting {
    targetDevices @0 :List(T.AudioDeviceId);
    syncPlayback @1 :Bool;
    latencyMode @2 :LatencyMode;
}

enum LatencyMode {
    unknown @0;       # Backend could not determine
    low @1;
    balanced @2;
    highQuality @3;
    custom @4;
}

# ── Audit-9: Audio Transport ────────────────────────────────────────────
# OPEN TOKEN, was an enum naming this decade's audio *servers*
# (pulseAudio, alsa, jack, pipewire) beside the transports.
#
# A sound server is an implementation, not a transport: TIMELESSNESS.md:25
# rejects "Open PulseAudio stream" as implementation detail, and the
# doctrine's own PipeWire→Rust-server swap test (DESIGN_PRINCIPLES.md:454)
# cites this file as its example. Naming the backends inside the contract
# makes that swap fail on the file that is supposed to prove it works, and
# it leaves a network-audio or embedded backend with no name to report
# except `custom @13`, which carries no semantics.
#
# The transport is therefore a backend-declared open token. Documented
# vocabulary (not exhaustive, not checked):
#   "usb", "pcm", "bluetooth-a2dp", "bluetooth-hfp", "hdmi", "spdif",
#   "network", "virtual", "builtin"
# An unrecognised token is ignored, never rejected (ai.capnp:43-47).

# ── Audit-9: Channel Layout ─────────────────────────────────────────────
# Kept as a typed enum. Unlike transport, a channel layout is a
# property of the audio content that a consumer must interpret
# numerically (which speaker is sample 4?), so the value set is closed
# by the geometry of the reproduction — a 7.1.4 or ambisonic layout
# needs an ordinal, but `other`/`custom` cover a backend-private
# arrangement, and the alternative (parsing free text) is how the
# previous revision shipped four untyped spellings of the same fact.
enum ChannelLayout {
    unknown @0;       # Backend could not determine
    mono @1;
    stereo @2;
    surround21 @3;   # was: surround2_1
    surround40 @4;   # was: surround4_0
    surround41 @5;   # was: surround4_1
    surround50 @6;   # was: surround5_0
    surround51 @7;   # was: surround5_1
    surround70 @8;   # was: surround7_0
    surround71 @9;   # was: surround7_1
    octagonal @10;
    hexagonal @11;
    ambisonicB1 @12;
    ambisonicB2 @13;
    ambisonicB3 @14;
    other @15;
    custom @16;
}

# ── Audit-9: Per-Role Duck Levels ──────────────────────────────────────
# Granular per-role duck configuration. Replaces the binary
# exempt/not-exempt model in GlobalDuckPolicy.exemptRoles with
# per-role target gains for fine-grained audio ducking.
struct PerRoleDuckLevel {
    role @0 :StreamRole;
    targetGain @1 :Float32;
    # Whether this role is completely exempt from ducking.
    exempt @2 :Bool;
}

# ── Audit-9: HRTF Data ─────────────────────────────────────────────────
# Transferable HRTF data for custom head-related transfer functions.
# Replaces the Text reference in SpatialProfile.hrtf with structured
# data that can carry impulse responses.
struct HrtfData {
    # Name/identifier for this HRTF dataset.
    name @0 :Text;
    # HRTF impulse response data (raw or compressed).
    impulseData @1 :T.DataHandle;
    # Sampling rate of the impulse response.
    sampleRate @2 :UInt32;
    # Number of measurement positions.
    positionCount @3 :UInt32;
    # Whether this is a personalized HRTF.
    personalized @4 :Bool;
    extensions @5 :T.StringMap; # open; backend-declared keys
}

# ═══════════════════════════════════════════════════════════════════════
# v0.0.2 additions — Audio Provider
#
# An audio driver is a capability. It accepts streams of PCM frames
# from the audio service and pushes them to its hardware. Replace
# the backend (Hound, ALSA, PipeWire, symphonia...) without
# recompiling consumers.
#
# REACHABILITY: this interface — and AudioDriverStream below it — were
# returned by no method anywhere in the protocol, so the entire driver
# half of this file was uncallable contract. The entry point is
# `Audio.openDriver` on interface Audio above; nothing else needs to
# know a driver exists.
# ═══════════════════════════════════════════════════════════════════════

interface AudioProvider {
    # Capability metadata for routing decisions.
    getCapabilities @0 () -> (caps :AudioProviderCaps);
    # Open an output or input stream. The driver decides how to
    # acknowledge completion (immediate, async, polled).
    openStream @1 (config :StreamConfig, direction :StreamDirection)
        -> (stream :AudioDriverStream,
           negotiatedFormat :T.AudioSampleFormat,
           negotiatedLayout :ChannelLayout,
           framesPerBuffer :UInt32);
    # Close a stream. T.AudioStreamId, not a bare UInt64: the file's
    # own header records that every stream id was promoted off UInt64,
    # and this one was missed — so a caller holding an `AudioStream`
    # had two spellings to choose between and no rule.
    closeStream @2 (streamId :T.AudioStreamId) -> (result :T.VoidResult);
    # Driver-defined health ping.
    ping @3 () -> (health :T.DriverHealth);
}

# What openStream agrees to is returned as named results, because the
# negotiated format is part of the contract and not an implementation
# detail: the previous revision's comment said "Framing is
# implementation-defined; consumer uses the negotiated sampleFormat"
# while openStream returned no negotiation outcome at all — so the frame
# boundary and the sample format were never agreed, and two
# independently written drivers could not interoperate without being
# tested against each other by hand.
#
#   negotiatedFormat  the format the driver actually opened at, which is
#                     the only format the submit path will accept
#   negotiatedLayout  the channel layout at that format
#   framesPerBuffer   frames per submit

struct AudioProviderCaps {
    # Sample rates in Hz this provider natively supports.
    sampleRates @0 :T.DataHandle;
    # Bits per sample natively supported.
    bitsPerSample @1 :T.DataHandle;
    # Channel layouts supported (1.0, 2.0, 5.1, 7.1, ambisonic, ...).
    channelLayouts @2 :List(Text);
    # Latency class in microseconds (driver's worst-case).
    latencyClass @3 :LatencyClass;
    # Whether this provider supports duplex (simultaneous in/out).
    duplex @4 :Bool;
    # Backend hardware class (HD-Audio, USB, Bluetooth, virtio-snd, ...).
    hardwareClasses @5 :List(Text);
    extensions @6 :T.StringMap; # open; backend-declared keys
}

enum LatencyClass {
    unknown @0;       # Backend could not determine
    ultraLow @1;  # <5ms (pro audio)
    low @2;  # <20ms (gaming, music production)
    standard @3;  # <50ms (general multimedia)
    high @4;  # <200ms (notifications, voice)
    relaxed @5;  # >200ms (background streaming)
    custom @6;
}

struct StreamConfig {
    sampleFormat @0 :T.AudioSampleFormat;
    channelLayout @1 :ChannelLayout;
    # Engagement profile — does this stream need ultra-low latency?
    latencyClass @2 :LatencyClass;
    # Suggested buffer duration in ms (driver may ignore).
    suggestedBufferMs @3 :UInt32;
    extensions @4 :T.StringMap; # open; backend-declared keys
}

enum StreamDirection {
    unknown @0;       # Backend could not determine
    playback @1;
    capture @2;
    duplex @3;
    custom @4;
}

interface AudioDriverStream {
    # Submit a buffer of decoded frames for playback, or read
    # captured frames.
    #
    # T.DataHandle, not inline `Data`. This is the driver boundary and
    # the hottest path in the file: 48 kHz stereo s16 is 192 KB/s per
    # stream, so a 10 ms buffer is 1,920 bytes submitted 100 times a
    # second per stream — and every inline submit copies its payload
    # into the message arena and then again into the driver's ring. On
    # N streams that is the dominant CPU cost of audio playback and
    # therefore the dominant idle-power cost on a battery device.
    # T.DataHandle's `inline` variant still covers sub-1 KB frames
    # cheaply, so the small case does not regress (ai.capnp:74-75;
    # this file's own HrtfData.impulseData already does this).
    #
    # Framing is fixed by AudioDriverOpenInfo.framesPerBuffer at the
    # negotiated format — see the note on openStream.
    submit @0 (frames :T.DataHandle) -> (result :T.VoidResult);
    drain @1 () -> (result :T.VoidResult);
    # Pause/resume without closing.
    pause @2 () -> (result :T.VoidResult);
    resume @3 () -> (result :T.VoidResult);
    # Position queries in sample frames (lower-bound latency-corrected).
    getPosition @4 () -> (position :UInt64);
}

# ═══════════════════════════════════════════════════════════════════════
# Audit-10: Timeless OS Audio Feature Types
# ═══════════════════════════════════════════════════════════════════════

# ── Sound Events ──────────────────────────────────────────────────────
# System sounds: clicks, alerts, notifications. Theme-able.
# Apps request sound events; OS decides volume/category routing.

struct SoundEvent {
    # Event identifier (e.g., "click", "alert.warning", "notification.new").
    eventId @0 :Text;
    # Optional parameterization (e.g., alert severity).
    params @1 :List(SoundEventParam);
    # Volume override (null = use category default).
    volume @2 :Float32;
    # Whether to respect silent/do-not-disturb mode.
    respectSilent @3 :Bool = true;
    extensions @4 :T.StringMap; # open; backend-declared keys
}

struct SoundEventParam {
    name @0 :Text;
    value @1 :Text;
    extensions @2 :T.StringMap; # open; backend-declared keys
}

struct SoundEventDef {
    id @0 :Text;
    name @1 :Text;
    category @2 :SoundCategory;
    description @3 :Text;
    # Default volume for this event (0.0 - 1.0).
    defaultVolume @4 :Float32;
    # Whether this event can be silenced by user.
    silencable @5 :Bool = true;
    extensions @6 :T.StringMap; # open; backend-declared keys
}

enum SoundCategory {
    unknown @0;       # Backend could not determine
    ui @1;           # Clicks, taps, UI feedback
    notification @2; # App notifications
    alert @3;        # System alerts, warnings
    alarm @4;        # Alarms, timers
    ringtone @5;     # Incoming calls
    media @6;        # Media playback
    navigation @7;   # Navigation prompts
    accessibility @8; # Accessibility alerts
    system @9;       # System events (boot, shutdown)
    custom @10;
}

# ── Audio Analysis ────────────────────────────────────────────────────
# Real-time audio analysis for monitoring, visualization, diagnostics.

struct AudioAnalysis {
    # Peak level per channel (0.0 - 1.0).
    peakLevels @0 :T.DataHandle;
    # RMS level per channel (0.0 - 1.0).
    rmsLevels @1 :T.DataHandle;
    # LUFS loudness (EBU R128).
    lufs @2 :Float32;
    # Loudness range (LRA).
    lra @3 :Float32;
    # True peak (dBTP).
    truePeak @4 :Float32;
    # Spectral centroid (Hz).
    spectralCentroid @5 :Float32;
    # Spectral rolloff (Hz).
    spectralRolloff @6 :Float32;
    # Zero crossing rate.
    zeroCrossingRate @7 :Float32;
    # Whether signal is below noise floor.
    isSilent @8 :Bool;
    # Timestamp of this analysis snapshot.
    sampledAt @9 :T.Timestamp;
    extensions @10 :T.StringMap; # open; backend-declared keys
}

interface AnalysisSubscription {
    # The caller states how many it will take, so a device arrival burst or a
    # focus flip-flop cannot flood one message (ai.capnp's own
    # `AISubscription.pull (maxEvents)` discipline). An unstated bound used to
    # let a producer outrun its consumer.
    pull @0 (maxEvents :UInt32) -> (analysis :AudioAnalysis);
    cancel @1 () -> T.VoidResult;
}

# ── Privacy Controls ──────────────────────────────────────────────────
# Microphone access control. OS-level firewall.

struct MicAccess {
    appId @0 :T.AppId;
    granted @1 :Bool;
    # What the app is allowed to capture.
    allowedSources @2 :List(MicSourceType);
    # Whether access is foreground-only.
    foregroundOnly @3 :Bool;
    # When access was last granted.
    grantedAt @4 :T.Timestamp;
    # When access expires (null = never).
    expiresAt @5 :T.Timestamp;
    # User-visible purpose string.
    purpose @6 :Text;
    extensions @7 :T.StringMap; # open; backend-declared keys
}

enum MicSourceType {
    unknown @0;       # Backend could not determine
    microphone @1;
    systemAudio @2;
    screenAudio @3;
    ambient @4;
    custom @5;
}

struct MicAccessEntry {
    appId @0 :T.AppId;
    access @1 :MicAccess;
    extensions @2 :T.StringMap; # open; backend-declared keys
}

# Microphone firewall policy.
#
# The previous shape carried `blockedApps`/`trustedApps` — app allow and
# deny lists. Those are permission strings, which
# DESIGN_PRINCIPLES.md:399 forbids outright ("The capability system IS
# the access control mechanism"), and they are also the wrong shape:
# an allow-list has to name every app that may ever use the microphone,
# so a 2046 backend must either invent app-id-to-capability mapping
# rules or ship a list that grants everything by omission.
#
# Authority is expressed once, at acquisition: `requestMicAccess`
# returns the canonical `Approval` reference (H2 — it used to return a
# `MicAccessDecision`, a second, audio-shaped decision grammar with a
# bespoke `receiptId :Text`), the approval produces the granted
# capability, and `revokeMicAccess` revokes it through the canonical
# revocation algebra. There is no list of
# names to keep in sync, and no second authority path for the same
# decision.
struct MicPolicy {
    # Default policy for new apps.
    defaultGrant @0 :MicGrantPolicy;
    # Whether to show indicator when mic is active.
    showIndicator @1 :Bool = true;
    # Whether to log all mic access.
    auditLog @2 :Bool = true;
    # Open metadata for backends that need to carry extra policy.
    properties @3 :T.StringMap;
}

enum MicGrantPolicy {
    unknown @0;       # Backend could not determine
    askEveryTime @1;
    foregroundOnly @2;
    alwaysAsk @3;
    denyAll @4;
}

# ── Safety Limits ─────────────────────────────────────────────────────
# Hearing protection. Enforces loudness limits.

struct LoudnessLimit {
    # Maximum integrated loudness (LUFS). EU regulation: -23 LUFS.
    maxLufs @0 :Float32;
    # Maximum true peak (dBTP). EU regulation: -1 dBTP.
    maxTruePeak @1 :Float32;
    # Maximum exposure time at current level (minutes).
    maxExposureMinutes @2 :UInt32;
    # Whether limit is enforced (false = advisory only).
    enforced @3 :Bool = true;
    # Action to take when limit exceeded.
    action @4 :SafetyAction;
}

enum SafetyAction {
    none @0;        # Advisory only
    reduceVolume @1; # Auto-reduce volume
    pause @2;       # Pause playback
    notify @3;      # Notify user
    custom @4;
}

struct LoudnessHistory {
    # Time series of LUFS measurements.
    samples @0 :List(LoudnessSample);
    # Average LUFS over duration.
    averageLufs @1 :Float32;
    # Maximum LUFS over duration.
    maxLufs @2 :Float32;
    # Whether exposure limit was reached.
    limitReached @3 :Bool;
}

struct LoudnessSample {
    timestamp @0 :T.Timestamp;
    lufs @1 :Float32;
    truePeak @2 :Float32;
}

enum SafetyMode {
    unknown @0;       # Backend could not determine
    off @1;          # No safety limits
    advisory @2;     # Show warnings, don't enforce
    moderate @3;     # Reduce volume at high levels
    strict @4;       # Enforce EU regulations
    parental @5;     # Strict limits for children
    custom @6;
}

# ── Audio Routing Intelligence ────────────────────────────────────────
# Smart routing based on context.

struct RoutingContext {
    # What the audio is for.
    usage @0 :StreamRole;
    # Current location (if available).
    location @1 :Text;
    # Connected devices.
    connectedDevices @2 :List(T.AudioDeviceId);
    # User preferences.
    preferences @3 :RoutingPreferences;
    extensions @4 :T.StringMap; # open; backend-declared keys
}

struct RoutingPreferences {
    # Preferred device type (if any).
    preferredDeviceType @0 :AudioDeviceType;
    # Whether to prefer lowest latency.
    preferLowLatency @1 :Bool;
    # Whether to prefer highest quality.
    preferHighQuality @2 :Bool;
    # Devices to never route to.
    excludeDevices @3 :List(T.AudioDeviceId);
}

struct RoutingRule {
    id @0 :Text;
    # Condition to match.
    condition @1 :RoutingCondition;
    # Action to take.
    action @2 :RoutingAction;
    # Priority (higher = evaluated first).
    priority @3 :Int32;
    # Whether rule is enabled.
    enabled @4 :Bool = true;
    extensions @5 :T.StringMap; # open; backend-declared keys
}

struct RoutingCondition {
    union {
        role @0 :StreamRole;
        device @1 :T.AudioDeviceId;
        app @2 :T.AppId;
        always @3 :Bool;
        custom @4 :Data;
    }
}

struct RoutingAction {
    union {
        routeTo @0 :T.AudioDeviceId;
        routeToType @1 :AudioDeviceType;
        exclude @2 :T.AudioDeviceId;
        duck @3 :Float32;
        custom @4 :Data;
    }
}

struct ActiveRoute {
    streamId @0 :T.AudioStreamId;
    deviceId @1 :T.AudioDeviceId;
    # Latency in microseconds.
    latencyUs @2 :UInt32;
    # Sample rate in Hz.
    sampleRate @3 :UInt32;
}

# ── Transport Abstraction ─────────────────────────────────────────────
# Abstract audio transport layer.

struct AudioTransportInfo {
    # Open backend-declared transport token — see the transport note above.
    transport @0 :Text;
    name @1 :Text;
    # Maximum channels supported.
    maxChannels @2 :UInt32;
    # Supported sample rates.
    sampleRates @3 :T.DataHandle;
    # Typical latency range (microseconds).
    minLatencyUs @4 :UInt32;
    maxLatencyUs @5 :UInt32;
    # Whether transport is currently available.
    available @6 :Bool;
    # Whether transport supports duplex.
    duplex @7 :Bool;
    extensions @8 :T.StringMap; # open; backend-declared keys
}

struct TransportPriority {
    # Open backend-declared transport token — see the transport note above.
    transport @0 :Text;
    # Priority (higher = preferred).
    priority @1 :Int32;
    extensions @2 :T.StringMap; # open; backend-declared keys
}

# ── Device Health ─────────────────────────────────────────────────────
# Device health monitoring and hot-plug events.

struct DeviceHealth {
    device @0 :T.AudioDeviceId;
    # Overall health status.
    status @1 :AudioHealth;
    # Temperature (millidegrees Celsius, null if unknown).
    temperature @2 :Int32;
    # Bit error rate (0-100%, null if unknown).
    bitErrors @3 :Float32;
    # Clock drift (ppm, null if unknown).
    clockDrift @4 :Float32;
    # Buffer underruns since last check.
    underruns @5 :UInt32;
    # Buffer overruns since last check.
    overruns @6 :UInt32;
    # Last health check timestamp.
    checkedAt @7 :T.Timestamp;
}

enum AudioHealth {
    unknown @0;
    healthy @1;
    degraded @2;
    failing @3;
    disconnected @4;
}

interface DeviceHealthSubscription {
    # The caller states how many it will take, so a device arrival burst or a
    # focus flip-flop cannot flood one message (ai.capnp's own
    # `AISubscription.pull (maxEvents)` discipline). An unstated bound used to
    # let a producer outrun its consumer.
    pull @0 (maxEvents :UInt32) -> (events :List(DeviceHealthEvent));
    cancel @1 () -> T.VoidResult;
}

struct DeviceHealthEvent {
    device @0 :T.AudioDeviceId;
    timestamp @1 :T.Timestamp;
    union {
        pluggedIn @2 :T.AudioDeviceId;
        unplugged @3 :T.AudioDeviceId;
        healthChanged @4 :DeviceHealth;
        errorDetected @5 :DeviceError;
        custom @6 :Data;
    }
}

struct DeviceError {
    code @0 :UInt32;
    message @1 :Text;
    # Whether error is recoverable.
    recoverable @2 :Bool;
    extensions @3 :T.StringMap; # open; backend-declared keys
}

# ── Multi-Zone Audio ──────────────────────────────────────────────────
# Spatial audio zones for multi-room/multi-area setups.

struct AudioZoneRequest {
    name @0 :Text;
    # Devices in this zone.
    devices @1 :List(T.AudioDeviceId);
    # Spatial position of zone center.
    position @2 :SpatialPosition;
    extensions @3 :T.StringMap; # open; backend-declared keys
}

struct AudioZone {
    zoneId @0 :Text;
    name @1 :Text;
    devices @2 :List(T.AudioDeviceId);
    position @3 :SpatialPosition;
    volume @4 :Float32;
    # Current route for this zone.
    route @5 :AudioRoute;
    extensions @6 :T.StringMap; # open; backend-declared keys
}

# ═══════════════════════════════════════════════════════════════════════
# CONFORMANCE TOKENS — conventions, NOT contract
#
# The recordable-data-type vocabulary. Before the H2 wave this was a
# closed `RecordableDataType` enum with a `custom` variant, so a 2046
# data type could only be reported as a bare ordinal carrying no
# semantics — and every consumer comparing
# `type == RecordableDataType.audio` lost the comparison. The tokens
# are open now: today's spellings are published, nothing requires them,
# and an unrecognised token MUST be ignored rather than rejected.
#
# They travel in `ApprovalRequest.metadata` under the key "dataTypes",
# comma-separated. They are CONTEXT — the authority is the `Capability`
# the approval produces.
# ═══════════════════════════════════════════════════════════════════════

const recordableDataTypeAudio        :Text = "audio";
const recordableDataTypeVideo        :Text = "video";
const recordableDataTypeBiometric    :Text = "biometric";
const recordableDataTypeEnvironmental :Text = "environmental";

# The microphone-source vocabulary, as open spellings. The state
# record (`MicAccess.allowedSources`) keeps the typed enum; the request
# carries the spellings as text in `ApprovalRequest.metadata` under
# "sources".
const micSourceMicrophone  :Text = "microphone";
const micSourceSystemAudio :Text = "systemAudio";
const micSourceScreenAudio :Text = "screenAudio";
const micSourceAmbient     :Text = "ambient";

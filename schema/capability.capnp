@0xa1b2c3d4e5f60034;
# SPDX-License-Identifier: Busl-1.1

# ═══════════════════════════════════════════════════════════════════════
# Capability — the universal currency of authority
#
# A capability is opaque, content-addressed proof that the holder may
# invoke a specific operation on a specific target, optionally
# constrained. It is backend-agnostic: a service that issues a capability
# has freedom in how it backs that capability (kernel object, signed
# token, distributed ledger). Applications see only the type, never the
# backing.
#
# Targets are textual paths into any namespace. Examples:
#   "audio/device/speaker"
#   "filesystem/path/~/Documents"
#   "input/keyboard/0"
#   "service/audio"
# Backends decide how to interpret each target; the protocol is timeless.
#
# ── AUTHORITY IS THE REFERENCE ─────────────────────────────────────────
#
# In Cap'n Proto RPC a capability IS a reference: holding it conveys the
# authority to call it. So authority is expressed by WHICH REFERENCE A
# CALLER HOLDS, granted once at acquisition, and every method below takes
# no authority token. `schema/ai.capnp` is the reference implementation
# (validator rule E3); this file is the second half — it owns attenuation
# and revocation so that no service ever re-specifies them.
#
# The exception, stated so it is not mistaken for a violation: the five
# methods that take a `Capability` parameter (attenuate, transfer, revoke,
# revokeControlled, evaluateCondition) act ON the capability named by that
# parameter. The parameter is the object under manipulation, not an
# authority token. There is exactly one file in the protocol where that is
# true, and this is it.
#
# Delegation lives here too. Delegating a capability to another holder is
# `attenuate` (weaken: fewer operations, tighter constraints) followed by
# `transfer` (hand the reference over). `DelegationChain` records the
# parentage so a revoked root takes its derivatives with it. There is no
# delegation method in boot.capnp, kernel.capnp or anywhere else — that
# was the pre-revamp state and it was a second, unenforced authority
# grammar.
#
# ── WHAT WAS DELETED, AND WHY ──────────────────────────────────────────
#
# negotiate / compose / proposeExchange / acceptExchange / rejectExchange /
# requestTransferApproval / approveTransfer / denyTransfer: a capability
# market with human approval flows. None of it is needed to prove an
# operation on a target, all of it had to be implemented and kept
# consistent, and a 2046 system gains nothing from it. Attenuation and
# transfer, both typed and both error-honest, cover the real cases.
#
# ── H7 + H2: THE APPROVAL PRIMITIVE — THE FIRST CAPABILITY ────────────
#
# THE HOLE H7 CLOSES: a peer that holds nothing could obtain nothing.
# `issue @0` says so out loud — "caller must hold authority by some
# out-of-band mechanism" — which is honest, but leaves the protocol with
# no contract-defined way to ACQUIRE the first authority. Approval is
# that way, and it is the whole flow in four steps:
#
#     request → approve/deny → scoped, expiring grant → receipt
#
# The requester submits what it wants and what it can prove; the
# provider decides; the decision comes back as a grant with an expiry,
# and the decision itself is recorded as the tree's canonical audit
# entry.
#
# THE HOLE H2 CLOSES: that flow was invented AGAIN, per domain, under a
# dozen different names — `recordConsent` in audio, `ContactConsent` in
# contacts, a `consentProof` blob in speech, an `adminApprovalRequired`
# flag in access, a `requiresConsent` denial reason in the compositor.
# Each domain carried its own request shape, its own decision shape and
# its own receipt-ish identifier, so "the user approved it" meant five
# different things, none of them the same as the canonical decision. One
# primitive now carries all of them: the `Approval*` family below.
#
# WHAT AN APPROVAL IS NOT — each of these would be a SECOND AUTHORITY
# GRAMMAR, which the doctrine forbids and E11/E18 measure:
#
#   - not a role model: no uid, no gid, no `CAP_*` flag, no role
#     string, no group name;
#   - not a location model: a path, a socket name or a bus name is a
#     PLACE, not a permission, and none of them is an input here;
#   - not a peer-identity model: the requester proves what it can
#     prove (an opaque `proof` the provider evaluates), and the
#     provider binds the grant to the HOLDER OF THE APPROVAL
#     REFERENCE — not to a name it was told to trust;
#   - not a consent-flow model: there is no second "consent" request
#     shape anywhere in the tree. A domain that needs an approval asks
#     for one with THIS grammar.
#
# THE PAIR WITH H0 (discovery.capnp): the provider ANNOUNCES itself
# with an attestation; the peer OBSERVES the announcement, verifies the
# attestation, learns the provider's address FROM THE ANNOUNCEMENT,
# reaches the provider's capability service there, and asks for approval
# THERE. The first grant flows from the provider's capability service —
# never from a path, never from a pre-shared path assumption, never from
# a peer-identity string.
# ═══════════════════════════════════════════════════════════════════════

using T = import "types.capnp";

struct Capability {
    # Opaque content-addressed identifier. Backend-specific binary token
    # (e.g., ed25519 signature, UUID, capability pointer). Kept as Data
    # because it is an opaque crypto token, not payload data — typically
    # 32-64 bytes, never exceeds 256 bytes.
    id @0 :Data;

    # Target this capability covers. Free-form textual address.
    # Resolution rules are backend-defined.
    target @1 :Text;

    # Operations granted.
    operations @2 :List(Operation);

    # Optional constraints.
    constraints @3 :Constraints;

    # Audit metadata.
    audit @4 :Audit;

    # When this capability expires (zero means never). Optional.
    expiry @5 :T.Timestamp;

    # Delegation chain tracking (parent→child→grandchild).
    chain @6 :DelegationChain;

    # Conditional validity. `type` is an OPEN token — network, time,
    # location and device are today's examples, not a closed list: a
    # condition invented in 2046 ("inside a trusted enclave") needs no
    # schema edit. Unrecognised condition types are ignored by consumers
    # and enforced by the backend that issued them.
    conditions @7 :List(CapabilityCondition);

    # Usage tracking metadata.
    usage @8 :CapabilityUsage;
}

# The delegation chain from root to this capability.
struct DelegationChain {
    # Root capability ID (the original issued capability).
    rootId @0 :Data;
    # Direct parent capability ID (the one this was attenuated from).
    parentId @1 :Data;
    # Depth from root (0 = root, 1 = direct child, etc.).
    depth @2 :UInt32;
    # Full chain of parent IDs from root to immediate parent.
    ancestors @3 :List(Data);
}

# A condition that must be true for the capability to be valid.
struct CapabilityCondition {
    # Condition identifier.
    conditionId @0 :UInt64;
    # Open condition token (e.g. "network", "time", "location", "device").
    type @1 :Text;
    # Condition-specific parameters (backend-defined).
    params @2 :T.StringMap;
}

# Usage tracking metadata.
struct CapabilityUsage {
    # Total number of times this capability has been used.
    useCount @0 :UInt64;
    # When this capability was last used.
    lastUsedAt @1 :T.Timestamp;
    # Which entities used this capability.
    usedBy @2 :List(Text);
    # Maximum allowed uses (0 = unlimited).
    maxUses @3 :UInt64;
    # Maximum number of delegation levels (0 = unlimited).
    maxDelegationDepth @4 :UInt32;
    extensions @5 :T.StringMap; # open; backend-declared keys
}

# The authority algebra. Closed because it is a grammar, not a fashion:
# a holder reads, writes, executes, subscribes, publishes, creates,
# destroys, attenuates, transfers and revokes — and `custom` carries a
# verb a backend needs that is not in this list. New values do not need
# to be added here to be usable: the field is an open list of tokens on
# the wire.
enum Operation {
    unknown @0;       # Backend could not determine
    read @1;
    write @2;
    execute @3;
    subscribe @4;
    publish @5;
    create @6;
    destroy @7;
    attenuate @8;
    transfer @9;
    revoke @10;
    custom @11;
}

struct Constraints {
    # Bounded time window (zero pair = unbounded).
    timeBox @0 :TimeBox;
    # Bounded rate budget (zero pair = unbounded).
    rateBox @1 :RateBox;
    # Path prefix the capability is scoped to (filesystem-style targets).
    pathPrefix @2 :Text;
    # Whether the capability is fungible across peer entities.
    shareable @3 :Bool = true;
    # Whether the holder can attenuate further.
    attenuatable @4 :Bool = true;
    extensions @5 :T.StringMap; # open; backend-declared keys
}

struct TimeBox {
    start @0 :T.Timestamp;   # Zero = since issue
    end @1 :T.Timestamp;     # Zero = until revoked
}

struct RateBox {
    # Maximum operations per window.
    maxOps @0 :UInt32;
    # Duration of the rate window.
    window @1 :T.Duration;
}

struct Audit {
    # Who issued this capability (service name, entity identifier).
    # Empty for self-minted capabilities.
    issuer @0 :Text;
    # Sequence number from issuer (monotonic per issuer).
    sequence @1 :UInt64;
    # Wall-clock issuance time.
    issuedAt @2 :T.Timestamp;
    # Optional cryptographic proof of issuance.
    # Backend-specific: ed25519, rsa, raw hmac, etc.
    # Kept as Data because it is an opaque crypto proof, not payload data.
    proof @3 :Data;
}

# ── The authority service ───────────────────────────────────────────────
# This is the root of the authority domain: like `AI` in ai.capnp it is
# handed to the caller by the host, so it is deliberately not returned by
# any method. Every interface below it is.
#
# `verify` returns T.BoolResult, which distinguishes "denied" from
# "un-enforceable" only through the Error code — a backend that cannot
# honour a constraint MUST say so with a non-permissionDenied code rather
# than answering `false` for two different reasons.

interface CapabilityService {
    # Issue a fresh capability from scratch (caller must hold authority by
    # some out-of-band mechanism; this is the genesis point).
    #
    # H7: the contract now defines that out-of-band mechanism —
    # `enroll @16` below is the approval path a peer that holds
    # NOTHING uses, and `approvalAdmin @17` is who decides it. An
    # implementation that exposes `issue` without that precondition
    # bypasses approval; the precondition is stated here and is
    # recorded as residual risk in the H7 receipt, because re-gating an
    # existing ordinal is a wire change this append-only wave does not
    # make.
    issue @0 (request :IssueRequest) -> (issued :Capability);

    # Verify a capability proves a requested operation on a target.
    verify @1 (request :VerifyRequest) -> (result :T.BoolResult);

    # Derive a weaker capability from a stronger one.
    # Requires the parent has `attenuate` in its operations — the
    # precondition is stated here and enforced by the backend, exactly
    # like every other precondition in this file.
    attenuate @2 (parent :Capability, drops :List(Operation), tighter :Constraints) -> (result :T.BoolResult);

    # Transfer to another holder (capability unchanged, registry updated).
    transfer @3 (cap :Capability, recipient :Text) -> (result :T.BoolResult);

    # Revoke and all derivatives.
    revoke @4 (cap :Capability) -> (result :T.BoolResult);

    # List capabilities held by the calling entity.
    list @5 (filter :CapabilityFilter, pagination :T.Pagination) -> (caps :List(Capability), totalCount :UInt32);

    # Subscribe to capability changes (issued, attenuated, revoked).
    # Holding the returned subscription IS the authority to pull.
    subscribe @6 () -> (subscription :CapabilitySubscription);

    # Refresh an expiring capability.
    refresh @7 (request :RefreshRequest) -> (capability :Capability);

    # Revoke with cascade control.
    revokeControlled @8 (cap :Capability, cascade :RevocationCascade) -> (result :T.BoolResult);

    # Create a named capability group.
    createGroup @9 (group :CapabilityGroup) -> T.VoidResult;

    # List capability groups.
    listGroups @10 (pagination :T.Pagination) -> (groups :List(CapabilityGroup), totalCount :UInt32);

    # Evaluate a capability condition.
    evaluateCondition @11 (cap :Capability, condition :CapabilityCondition) -> (valid :Bool);

    # Take a point-in-time snapshot of all capabilities.
    snapshot @12 () -> (capabilities :List(Capability));

    # Query the audit trail with filters.
    queryAudit @13 (filter :AuditFilter) -> (entries :List(AuditEntry), total :UInt32);

    # Export audit trail for compliance.
    exportAudit @14 (request :AuditExportRequest) -> (data :T.DataHandle);

    # Generate a compliance report for a time window.
    generateComplianceReport @15 (windowStart :T.Timestamp, windowEnd :T.Timestamp) -> (report :ComplianceReport);

    # ── H7 + H2: the first capability, and the one approval primitive ──
    # Request authority for the first time. The requester holds
    # NOTHING: it names what it wants, proves what it can, and the
    # provider decides. The decision arrives on the returned
    # approval reference — a reference, a bounded pull and a cancel,
    # the tree's one subscription model.
    #
    # The method NAME is the pre-H2 spelling and stays: it is an
    # existing ordinal and this wave does not rename shipped methods.
    # What it carries is the canonical grammar.
    enroll @16 (request :ApprovalRequest) -> (approval :Approval);

    # The gated approval surface. Holding the returned reference IS
    # the authority to decide approvals; no method takes a token.
    #
    # The method NAME changed from `enrollmentAdmin` to `approvalAdmin`
    # in the H2 wave: the vocabulary it serves is now the canonical
    # approval grammar, and a name that says "enrollment" for the
    # approval surface was the last place the old vocabulary hid. The
    # ORDINAL did not move (@17 is @17).
    approvalAdmin @17 (authority :Capability) -> (admin :ApprovalAdmin);
}

# Cascade control for revocation.
enum RevocationCascade {
    unknown @0;       # Backend could not determine
    subtree @1;       # Revoke this capability and all descendants
    children @2;      # Revoke only direct children
    all @3;           # Revoke all derivatives anywhere
    issuer @4;        # Revoke all capabilities from the same issuer
    custom @5;
}

# Refresh an expiring capability.
struct RefreshRequest {
    # The capability to refresh.
    capability @0 :Capability;
    # New expiry timestamp.
    newExpiry @1 :T.Timestamp;
    # Tighter constraints (optional, for progressive tightening).
    tighterConstraints @2 :Constraints;
    extensions @3 :T.StringMap; # open; backend-declared keys
}

# Named bundle of capabilities.
struct CapabilityGroup {
    # Human-readable group name (e.g. "standard-app", "admin").
    name @0 :Text;
    # Capabilities in this group.
    capabilities @1 :List(Capability);
    # Description of what this group grants.
    description @2 :Text;
    # Whether the group can be shared with other entities.
    shareable @3 :Bool;
    extensions @4 :T.StringMap; # open; backend-declared keys
}

struct IssueRequest {
    target @0 :Text;
    operations @1 :List(Operation);
    constraints @2 :Constraints;
    # Recipient entity identifier (service name, user ID, node ID).
    # Backend interprets based on its identity model.
    recipient @3 :Text;
    proof @4 :Data;
}

struct VerifyRequest {
    cap @0 :Capability;
    operation @1 :Operation;
    target @2 :Text;
    extensions @3 :T.StringMap; # open; backend-declared keys
}

struct CapabilityFilter {
    targetPrefix @0 :Text;
    operations @1 :List(Operation);
    onlyActive @2 :Bool = true;
    # Filter by issuer.
    issuer @3 :Text;
    # Filter by delegation depth (max depth to return).
    maxDepth @4 :UInt32;
    extensions @5 :T.StringMap; # open; backend-declared keys
}

# `unknown @0 :T.UnknownEvent` is the R7 terminator (TIMELESSNESS.md:98):
# a backend forwards an event kind this schema does not name, with its
# discriminant and payload intact, instead of squeezing it into a string.
struct CapabilityEvent {
    union {
        issued @0 :Capability;
        revoked @1 :Capability;
        attenuated @2 :AttenuationEvent;
        transferred @3 :TransferEvent;
        # Notification when a capability is revoked (for the holder).
        revocationNotice @4 :RevocationNoticeEvent;
        unknown @5 :T.UnknownEvent;
    }
}

struct AttenuationEvent {
    parent @0 :Capability;
    derived @1 :Capability;
    droppedOps @2 :List(Operation);
    extensions @3 :T.StringMap; # open; backend-declared keys
}

struct TransferEvent {
    cap @0 :Capability;
    from @1 :Text;
    to @2 :Text;
    extensions @3 :T.StringMap; # open; backend-declared keys
}

struct RevocationNoticeEvent {
    # The capability that was revoked.
    cap @0 :Capability;
    # Who revoked it.
    revokedBy @1 :Text;
    # Reason for revocation.
    reason @2 :Text;
    # When the revocation occurred.
    timestamp @3 :T.Timestamp;
    # Whether all derivatives were also revoked.
    cascadeApplied @4 :Bool;
    extensions @5 :T.StringMap; # open; backend-declared keys
}

# One pull path only: hold the subscription reference and pull from it.
# The pre-revamp `CapabilityService.pull (subscription)` was a second
# identity path for the same subscription — the two-authority-paths
# anti-pattern (DESIGN_PRINCIPLES.md:394-396).
interface CapabilitySubscription {
    # Deprecated: use pullPaginated for bounded results.
    pull @0 () -> (events :List(CapabilityEvent));
    cancel @1 () -> T.VoidResult;
    # Paginated pull — returns at most `limit` events starting from `offset`.
    pullPaginated @2 (pagination :T.Pagination) -> (result :CapabilityPullResult);
}

struct CapabilityPullResult {
    events    @0 :List(CapabilityEvent);
    totalCount @1 :UInt32;
    extensions @2 :T.StringMap; # open; backend-declared keys
}

# ── Capability Audit ────────────────────────────────────────────────────
# The full lifecycle for compliance and forensic review. `Audit` above
# captures issuance metadata; this captures everything that happened to a
# capability afterwards.

struct AuditEntry {
    # Unique audit identifier.
    auditId @0 :UInt64;
    # When the auditable event occurred.
    timestamp @1 :T.Timestamp;
    # The capability this entry relates to.
    capabilityId @2 :Data;
    # Type of auditable event.
    eventType @3 :AuditEventType;
    # Who initiated the action (entity identifier).
    actor @4 :Text;
    # Optional target entity (e.g., recipient of a transfer).
    target @5 :Text;
    # Free-form human-readable description of the event.
    description @6 :Text;
    # Structured key-value metadata for the event.
    metadata @7 :T.StringMap;
    # Cryptographic proof of the event (optional).
    proof @8 :Data;
}

enum AuditEventType {
    unknown @0;       # Backend could not determine
    issued @1;
    attenuated @2;
    transferred @3;
    revoked @4;
    refreshed @5;
    verified @6;
    conditionChecked @7;
    groupCreated @8;
    groupModified @9;
    snapshotTaken @10;
    custom @11;
    approvalRequested @12;
    approvalApproved @13;
    approvalDenied @14;
}

struct AuditFilter {
    # Filter identifier.
    filterId @0 :UInt64;
    # Only events after this timestamp.
    since @1 :T.Timestamp;
    # Only events before this timestamp.
    until @2 :T.Timestamp;
    # Filter by event type.
    eventTypes @3 :List(AuditEventType);
    # Filter by actor.
    actor @4 :Text;
    # Filter by capability ID prefix.
    capabilityPrefix @5 :Data;
    # Pagination.
    pagination @6 :T.Pagination;
}

struct AuditExportRequest {
    # Export format (e.g., "json", "csv", "siem") — open token.
    format @0 :Text;
    # Filter for the export window.
    filter @1 :AuditFilter;
    # Whether to include proof fields in the export.
    includeProofs @2 :Bool;
    extensions @3 :T.StringMap; # open; backend-declared keys
}

struct ComplianceReport {
    # Time window this report covers.
    windowStart @0 :T.Timestamp;
    windowEnd @1 :T.Timestamp;
    # Total capabilities active during this window.
    totalCapabilities @2 :UInt32;
    # Capabilities issued during this window.
    issuedCount @3 :UInt32;
    # Capabilities revoked during this window.
    revokedCount @4 :UInt32;
    # Capabilities transferred during this window.
    transferredCount @5 :UInt32;
    # Average delegation depth.
    avgDelegationDepth @6 :Float32;
    # Number of expired capabilities.
    expiredCount @7 :UInt32;
    # Compliance status.
    status @8 :ComplianceStatus;
    # Non-compliance findings.
    findings @9 :List(ComplianceFinding);
    extensions @10 :T.StringMap; # open; backend-declared keys
}

enum ComplianceStatus {
    unknown @0;
    compliant @1;
    nonCompliant @2;
    partial @3;
    custom @4;
}

struct ComplianceFinding {
    # Severity of the finding.
    severity @0 :ComplianceSeverity;
    # Description of the finding.
    description @1 :Text;
    # The capability or group that triggered the finding.
    target @2 :Text;
    # Recommended remediation.
    recommendation @3 :Text;
    extensions @4 :T.StringMap; # open; backend-declared keys
}

enum ComplianceSeverity {
    unknown @0;       # Backend could not determine
    info @1;
    warning @2;
    critical @3;
    custom @4;
}

# ═══════════════════════════════════════════════════════════════════════
# H7 + H2 — THE APPROVAL PRIMITIVE
#
# The shapes behind `enroll @16` and `approvalAdmin @17`. The file's
# header states the doctrine; this section is the shape.
#
# H2 renamed this family from `Enrollment*` to `Approval*` and made it
# the tree's ONE approval grammar. Before this wave the protocol had a
# dozen consent vocabularies — `recordConsent` in audio, `ContactConsent`
# in contacts, a `consentProof` blob in speech, an
# `adminApprovalRequired` flag in access, a `requiresConsent` denial
# reason in the compositor — each with its own request shape, its own
# decision shape and its own receipt-ish identifier. They are folded
# here: a domain that needs an approval asks with `ApprovalRequest` and
# gets an `Approval` reference; the decision is an `ApprovalOutcome`;
# the grant is an `ApprovalGrant` carrying the canonical `Capability`;
# the receipt is the canonical `AuditEntry`.
#
# The two halves of one flow, and the difference between them:
#
#   ApprovalRequest   what the REQUESTER asks for. Target, operations,
#                     scope, expiry, proof, context. Never a decision.
#   ApprovalTerms     what the APPROVER grants. Operations, scope,
#                     expiry. The provider may narrow, never widen.
#
# A domain's own vocabulary (which data types a recording covers, which
# contact is being shared, which scope token applies) is CONTEXT, and
# context is `metadata :T.StringMap` — never authority. The scope
# tokens the tree publishes live at the bottom of this file.
# ═══════════════════════════════════════════════════════════════════════

# The request a new peer submits when it holds nothing yet.
struct ApprovalRequest {
    # The target the grant should cover — the same free-form target
    # vocabulary `IssueRequest.target` uses. The backend resolves it;
    # the protocol never says what a target means.
    target @0 :Text;
    # The operations requested: the canonical authority algebra, never
    # a list of strings.
    operations @1 :List(Operation);
    # The scope requested. The provider may narrow it; it should not
    # grant more than was asked for.
    constraints @2 :Constraints;
    # When the grant should die. A first grant is ALWAYS expiring: an
    # approval that states no expiry is refused, because an eternal
    # first capability is exactly what this surface exists to
    # prevent. The issued capability carries it in `Capability.expiry`.
    expiresAt @3 :T.Timestamp;
    # The proof the requester presents. The protocol names no form: a
    # signed challenge response, an attestation quote, a pairing
    # secret — whatever the provider's policy accepts. Opaque, and a
    # DataHandle because it may be large.
    proof @4 :T.DataHandle;
    # Context for the approver (why, for what, what to show the human).
    # Never authority.
    metadata @5 :T.StringMap;
}

# The terms of a grant: what is allowed, and for how long.
struct ApprovalTerms {
    # The operations granted — a subset of what the request asked for.
    operations @0 :List(Operation);
    # The scope granted: which subtree, which rate, whether the holder
    # may pass it on. The same `Constraints` shape every other grant
    # carries.
    constraints @1 :Constraints;
    # When the grant dies. ALWAYS set: the same pairing
    # `RefreshRequest` uses (`newExpiry` + `tighterConstraints`), for
    # the same reason — a lifetime stated once and carried in
    # `Capability.expiry`.
    expiresAt @2 :T.Timestamp;
    # Free-form metadata. Never authority.
    metadata @3 :T.StringMap;
}

# An approved request: the grant, and the receipt that records it.
struct ApprovalGrant {
    # The grant itself: a `Capability`, like every other authority in
    # the protocol. Scoped by its constraints; dead at its expiry.
    capability @0 :Capability;
    # The canonical audit receipt — `AuditEntry`, the tree's ONE
    # authority audit shape. The receipt is the tree's grammar USED,
    # not a bespoke approval receipt.
    receipt @1 :AuditEntry;
    # Free-form metadata. Never authority.
    metadata @2 :T.StringMap;
}

# A refused request: the reason the requester sees, and the receipt
# the auditor reads. A denial is auditable too.
struct ApprovalDenial {
    # Why the request was refused. The reason IS the answer; a denial
    # with no reason is not honest.
    reason @0 :Text;
    # The canonical audit receipt for the refusal.
    receipt @1 :AuditEntry;
    # Free-form metadata. Never authority.
    metadata @2 :T.StringMap;
}

# A request that has not been decided yet.
struct ApprovalPending {
    # When the request was submitted.
    requestedAt @0 :T.Timestamp;
    # The provider-issued handle for this request. It identifies the
    # REQUEST for the approver's list; it grants nothing and names
    # nobody.
    requestId @1 :ApprovalRequestId;
    # Free-form metadata. Never authority.
    metadata @2 :T.StringMap;
}

# A provider asking for more before it decides.
struct ApprovalChallenge {
    # The opaque challenge bytes. The provider says WHAT it wants in
    # `metadata`; the bytes carry the challenge. The protocol names no
    # form: a nonce to sign, a question to answer, a second factor to
    # present.
    challenge @0 :T.DataHandle;
    # What the provider wants, for the requester's UI.
    metadata @1 :T.StringMap;
}

# What the provider decided.
struct ApprovalOutcome {
    union {
        # Approved: the scoped, expiring grant, and its receipt.
        granted @0 :ApprovalGrant;
        # Refused: the reason, and its receipt.
        denied @1 :ApprovalDenial;
        # Not decided yet.
        pending @2 :ApprovalPending;
        # A decision kind this schema does not name.
        unknown @3 :T.UnknownEvent;
    }
}

# One event on the approval stream.
struct ApprovalEvent {
    timestamp @0 :T.Timestamp;
    union {
        # The provider decided.
        decided @1 :ApprovalOutcome;
        # The provider needs something more from the requester.
        challenged @2 :ApprovalChallenge;
        # A kind this schema does not name.
        unknown @3 :T.UnknownEvent;
    }
}

# A request as the approver sees it.
struct ApprovalRecord {
    # The provider-issued handle for the request.
    requestId @0 :ApprovalRequestId;
    # The request as submitted.
    request @1 :ApprovalRequest;
    # When it was submitted.
    requestedAt @2 :T.Timestamp;
    # Whether a decision has been made.
    decided @3 :Bool;
    # The grant, when it was approved.
    grant @4 :ApprovalGrant;
    # Free-form metadata. Never authority.
    metadata @5 :T.StringMap;
}

# The provider-issued handle for one approval request. Opaque: it
# identifies a REQUEST for the approver's list, grants nothing, and
# names nobody.
struct ApprovalRequestId {
    id @0 :UInt64;
}

# The requester's handle on one approval request. Holding it IS the
# authority to observe the outcome and to answer a challenge; no
# method takes a token.
interface Approval {
    # Bounded pull: the caller states how many events it will take, so
    # a burst of provider events cannot flood one message.
    pull @0 (maxEvents :UInt32) -> (events :List(ApprovalEvent));
    # Answer a challenge the provider issued.
    answer @1 (proof :T.DataHandle) -> T.VoidResult;
    # Withdraw the request. A decision the provider has not yet made is
    # void; a decision already made stands, and stays audited.
    cancel @2 () -> T.VoidResult;
}

# The provider's approval surface. Holding the returned reference IS
# the authority to decide approvals: no method takes a token.
interface ApprovalAdmin {
    # Approve a pending request: issue the scoped, expiring grant and
    # return it with its canonical audit receipt.
    approve @0 (requestId :ApprovalRequestId, terms :ApprovalTerms)
             -> (grant :ApprovalGrant);
    # Refuse a pending request. The reason is what the requester sees;
    # the receipt is what the auditor reads.
    deny @1 (requestId :ApprovalRequestId, reason :Text) -> (receipt :AuditEntry);
    # The requests waiting for a decision.
    listPending @2 (pagination :T.Pagination)
               -> (requests :List(ApprovalRecord), total :UInt32);
}

# ═══════════════════════════════════════════════════════════════════════
# CONFORMANCE TOKENS — conventions, NOT contract
#
# The approval SCOPE vocabulary: an open token saying WHAT an approval
# covers, so a provider can grant "sharing" without granting
# "marketing". These spellings moved here from contacts.capnp's
# `consent*` constants in the H2 wave — the scope belongs to the
# approval grammar, not to the contact domain that happened to publish
# it first.
#
# Nothing requires these tokens, and an unrecognised token MUST be
# ignored rather than rejected: a 2046 jurisdiction needs
# "profiling", "automatedDecision" or "crossBorderTransfer", and a
# closed list could not record a lawful refusal.
#
# A scope token is CONTEXT, never authority. It travels in
# `ApprovalRequest.metadata` under the key "scope" (and in
# `ApprovalTerms.metadata` when the approver narrows it); the
# authority is the `Capability` the approval produces, and its scope is
# `Capability.constraints`.
# ═══════════════════════════════════════════════════════════════════════

const approvalScopeStorage   :Text = "storage";
const approvalScopeSharing   :Text = "sharing";
const approvalScopeAnalytics :Text = "analytics";
const approvalScopeMarketing :Text = "marketing";
const approvalScopeAll       :Text = "all";

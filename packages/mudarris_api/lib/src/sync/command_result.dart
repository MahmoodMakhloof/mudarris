/// The per-command outcome of a batch.
enum CommandStatus {
  /// Done; the command leaves the outbox.
  applied,

  /// Permanently invalid, whatever its `code` (the set is open): drop it, tell the user, never resend.
  rejected,

  /// Transient: nothing was stored for this command or any later one. Stop the batch here and resend later.
  retry,
}

/// One entry of `results`, in the same order as the commands sent.
class CommandResult {
  const CommandResult({
    required this.commandId,
    required this.status,
    this.entityId,
    this.data,
    this.replayed = false,
    this.code,
    this.message,
    this.details,
    this.rawStatus,
    this.statusRecognized = true,
  });

  /// An unknown `status` decodes as [CommandStatus.retry], so a command the client does not
  /// understand the answer to is kept and resent rather than dropped. [rawStatus] and
  /// [statusRecognized] let the outbox count such answers and quarantine the command after
  /// a few, instead of resending it forever.
  factory CommandResult.fromJson(Map<String, dynamic> json) => CommandResult(
    commandId: json['commandId'] as String,
    rawStatus: json['status']?.toString(),
    statusRecognized: const {
      'applied',
      'rejected',
      'retry',
    }.contains(json['status']),
    status: switch (json['status']) {
      'applied' => CommandStatus.applied,
      'rejected' => CommandStatus.rejected,
      _ => CommandStatus.retry,
    },
    entityId: json['entityId'] as String?,
    data: (json['data'] as Map?)?.cast<String, dynamic>(),
    replayed: json['replayed'] == true,
    code: json['code'] as String?,
    message: json['message'] as String?,
    details: (json['details'] as Map?)?.cast<String, dynamic>(),
  );

  final String commandId;
  final CommandStatus status;

  /// The affected entity (may differ from the id sent, see `lesson.create`).
  final String? entityId;

  /// Only where a command documents it (e.g. `{cardCode}`, `{canonicalId}`).
  final Map<String, dynamic>? data;

  /// A stored result returned again; treat it exactly like the original.
  final bool replayed;

  /// Rejection code (open set; unknown codes get a generic message).
  final String? code;
  final String? message;

  /// Structured rejection details where the server sends them (plan-limit refusals:
  /// `{resource, limit, used}`); null otherwise.
  final Map<String, dynamic>? details;

  bool get isPlanLimit => code == 'plan_limit_reached';
  bool get isSuspended => code == 'subscription_suspended';

  /// The `status` exactly as the server sent it (null when absent).
  final String? rawStatus;

  /// False when [rawStatus] is not `applied`, `rejected` or `retry` ([status] is then
  /// [CommandStatus.retry]).
  final bool statusRecognized;
}

/// The `POST /sync/commands` answer.
class CommandBatchResult {
  const CommandBatchResult({required this.results, required this.seq});

  factory CommandBatchResult.fromJson(Map<String, dynamic> json) =>
      CommandBatchResult(
        results: [
          for (final r in json['results'] as List)
            CommandResult.fromJson((r as Map).cast<String, dynamic>()),
        ],
        seq: json['seq'] as int,
      );

  final List<CommandResult> results;

  /// The tenant head after the batch; acked rows can be cleared once the cursor reaches it.
  final int seq;
}

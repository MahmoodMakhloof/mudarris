/// One outbox command, exactly as `POST /sync/commands` carries it.
///
/// Once sent, a command is immutable: never regenerate [commandId] and never edit
/// [payload] (docs/SYNC_PROTOCOL.md "Client outbox rules").
class Command {
  const Command({
    required this.commandId,
    required this.type,
    required this.payload,
    required this.clientTs,
  });

  factory Command.fromJson(Map<String, dynamic> json) => Command(
    commandId: json['commandId'] as String,
    type: json['type'] as String,
    payload: json['payload'] as Object,
    clientTs: json['clientTs'] as String,
  );

  /// Client-generated uuid (v7), unique per logical command.
  final String commandId;

  /// A registered command type such as `student.patch`.
  final String type;

  /// Any JSON value; each type validates its own shape.
  final Object payload;

  /// Device clock with seconds and offset, e.g. `2026-12-01T09:30:00+02:00`.
  final String clientTs;

  /// Keys in the documented wire order.
  Map<String, Object?> toJson() => {
    'commandId': commandId,
    'type': type,
    'payload': payload,
    'clientTs': clientTs,
  };

  /// The request body: `{"commands": [...]}`.
  static Map<String, Object?> envelope(List<Command> commands) => {
    'commands': [for (final c in commands) c.toJson()],
  };
}

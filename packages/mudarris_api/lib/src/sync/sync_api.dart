import '../http/api_client.dart';
import '../http/api_exception.dart';
import 'changes_page.dart';
import 'command.dart';
import 'command_result.dart';

/// The answer to a command batch does not line up with the batch (wrong count, or a
/// result whose `commandId` is not the command at that index). The client must treat
/// it as a transport failure and resend, never apply it.
class ResultMismatchException extends FormatException {
  const ResultMismatchException(super.message);
}

/// `POST /sync/commands` and `GET /sync/changes` (docs/SYNC_PROTOCOL.md).
///
/// Transport outcomes are left to the caller (the outbox): `ApiException` with status
/// 401 (after the client's single refresh), 413, 400, 429, 5xx, and `NetworkException`.
class SyncApi {
  SyncApi(this._api);

  final ApiClient _api;

  static const maxBatch = 100;
  static const maxLimit = 1000;

  /// Sends 1..[maxBatch] commands in order. The answer must hold one result per command,
  /// same order and ids (compared lowercase), else [FormatException].
  Future<CommandBatchResult> postCommands(List<Command> commands) async {
    if (commands.isEmpty || commands.length > maxBatch) {
      throw ArgumentError.value(
        commands.length,
        'commands',
        'must be 1..$maxBatch',
      );
    }
    final r = await _api.send(
      'POST',
      '/sync/commands',
      json: Command.envelope(commands),
    );
    final out = CommandBatchResult.fromJson(r.jsonMap);
    if (out.results.length != commands.length) {
      throw ResultMismatchException(
        'expected ${commands.length} results, got ${out.results.length}',
      );
    }
    for (var i = 0; i < commands.length; i++) {
      if (out.results[i].commandId.toLowerCase() !=
          commands[i].commandId.toLowerCase()) {
        throw ResultMismatchException(
          'result $i does not answer command $i',
        );
      }
    }
    return out;
  }

  /// One feed page after [after]. A `409 cursor_ahead` throws [CursorAheadException].
  Future<ChangesPage> changes({required int after, int limit = 500}) async {
    if (after < 0) throw ArgumentError.value(after, 'after', 'must be >= 0');
    if (limit < 1 || limit > maxLimit) {
      throw ArgumentError.value(limit, 'limit', 'must be 1..$maxLimit');
    }
    try {
      final r = await _api.send(
        'GET',
        '/sync/changes',
        query: {'after': '$after', 'limit': '$limit'},
      );
      return ChangesPage.fromJson(r.jsonMap);
    } on ApiException catch (e) {
      if (e.status == 409 && e.code == 'cursor_ahead') {
        throw CursorAheadException(after: after, message: e.message);
      }
      rethrow;
    }
  }
}

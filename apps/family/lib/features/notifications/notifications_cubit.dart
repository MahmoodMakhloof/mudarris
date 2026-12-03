import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:mudarris_api/mudarris_api.dart';

import '../../core/decode_recheck.dart';
import '../../data/family_read_repository.dart';
import '../../data/keyring_store.dart';

const notificationsPath = '/family/notifications';
const notificationsPageSize = 30;

/// One notification of the merged inbox, tagged with the key (child and
/// teacher) it came from. [fresh] is true when it was unseen when the inbox
/// opened (kept for the highlight after the `seen` mark lands).
class InboxItem {
  const InboxItem(this.n, this.entry, {this.fresh = false});
  final FamilyNotification n;
  final KeyEntry entry;
  final bool fresh;
}

class NotificationsState {
  const NotificationsState({
    this.items = const [],
    this.unseen = 0,
    this.hasMore = false,
    this.loadingMore = false,
    this.refreshing = false,
    this.loaded = false,
    this.rechecking = false,
    this.keyCount = 0,
    this.fetchedAt,
    this.error,
  });
  final List<InboxItem> items;

  /// The sum of `unseen` over the keys (the app-icon badge).
  final int unseen;
  final bool hasMore;
  final bool loadingMore;
  final bool refreshing;

  /// Every key's first page has been heard from (data or failure).
  final bool loaded;
  final bool rechecking;
  final int keyCount;

  /// The oldest `fetched_at` among the keys that have data.
  final DateTime? fetchedAt;

  /// The first failure of a key's first page (a 401 drop is not one).
  final FamilyReadError? error;
}

class _Feed {
  _Feed(this.entry, this.index, this.follow, this.followMore);
  final KeyEntry entry;
  final int index;
  final DecodeRecheck follow;
  final DecodeRecheck followMore;
  final pages = <Cached<NotificationPage>?>[];
  final cursors = <String?>[];
  final subs = <StreamSubscription<Cached<NotificationPage>>>[];
  bool seenSent = false;
  Set<String> fresh = {};
}

/// The merged inbox of every key on the device, newest first.
///
/// - each key is paged on its own (`limit=30`, then `before=<that key's last
///   item id>` verbatim); the pages are merged by `createdAt` descending, then
///   `id` descending (the server's order), then key order, so the result never
///   depends on which key answered first;
/// - once every key has answered, each key with something to show gets exactly
///   one `POST /family/notifications/seen` with its newest visible id. A `404`
///   (or any other failure) is ignored; a `401` drops only that key;
/// - a body that does not decode, or a `403`, goes through [DecodeRecheck].
class NotificationsCubit extends Cubit<NotificationsState> {
  NotificationsCubit({
    required FamilyReadRepository reads,
    required KeyringStore keyring,
    required FamilyApi api,
    required Future<bool> Function(String entryId) recheckScope,
  }) : _reads = reads,
       _keyring = keyring,
       _api = api,
       _recheck = recheckScope,
       super(const NotificationsState()) {
    _droppedSub = _reads.dropped.listen(_onDropped);
    unawaited(_start());
  }

  final FamilyReadRepository _reads;
  final KeyringStore _keyring;
  final FamilyApi _api;
  final Future<bool> Function(String entryId) _recheck;
  final _feeds = <_Feed>[];
  StreamSubscription<KeyDropped>? _droppedSub;

  static Map<String, String> _query(String? before) => {
    'limit': '$notificationsPageSize',
    'before': ?before,
  };

  Future<void> _start() async {
    final entries = await _keyring.entries();
    if (isClosed) return;
    for (var i = 0; i < entries.length; i++) {
      final e = entries[i];
      DecodeRecheck rc() =>
          DecodeRecheck(reads: _reads, entryId: e.entryId, recheck: _recheck);
      final f = _Feed(e, i, rc(), rc())
        ..pages.add(null)
        ..cursors.add(null);
      _feeds.add(f);
    }
    if (_feeds.isEmpty) {
      emit(const NotificationsState(loaded: true));
      return;
    }
    for (final f in _feeds) {
      f.subs.add(
        _reads
            .watch<NotificationPage>(
              f.entry.entryId,
              notificationsPath,
              NotificationPage.fromJson,
              query: _query(null),
            )
            .listen((c) => _onPage(f, 0, c)),
      );
    }
  }

  void _onDropped(KeyDropped d) {
    final i = _feeds.indexWhere((f) => f.entry.entryId == d.entryId);
    if (i < 0) return;
    final f = _feeds.removeAt(i);
    for (final s in f.subs) {
      unawaited(s.cancel());
    }
    if (!isClosed) {
      // The dropped key may have been the one the others were waiting on.
      _maybeSendSeen();
      _publish();
    }
  }

  void _onPage(_Feed f, int i, Cached<NotificationPage> c) {
    if (isClosed || !_feeds.contains(f) || i >= f.pages.length) return;
    f.pages[i] = c;
    final rc = i == 0 ? f.follow : f.followMore;
    final follow = rc.arm(c as Cached<Object>);
    if (i == 0) _maybeSendSeen();
    _publish();
    if (follow) {
      unawaited(
        rc.run(notificationsPath, () {
          if (!isClosed) _publish();
        }, query: _query(f.cursors[i])),
      );
    }
  }

  bool _settled(_Feed f) {
    final p = f.pages.first;
    return p != null && !p.refreshing && !f.follow.rechecking;
  }

  /// One `seen` per key, after every key has answered: its newest visible id.
  void _maybeSendSeen() {
    if (_feeds.any((f) => !_settled(f))) return;
    for (final f in _feeds) {
      if (f.seenSent) continue;
      final p = f.pages.first!;
      final data = p.data;
      if (data == null || p.error != null) continue; // offline: next time
      f.seenSent = true;
      final visible = [
        for (final n in data.items)
          if (_shown(f, n)) n,
      ];
      if (visible.isEmpty) continue;
      f.fresh = {
        for (final n in visible)
          if (!n.seen) n.id,
      };
      unawaited(_sendSeen(f, visible.first.id));
    }
  }

  Future<void> _sendSeen(_Feed f, String upTo) async {
    final id = f.entry.entryId;
    try {
      final token = await _keyring.token(id);
      if (token == null) return;
      try {
        await _api.seen(token, upTo);
      } on ApiException catch (e) {
        if (e.status == 401) await _reads.dropIfUnauthorized(id, token);
        if (e.status == 403) await _recheckWrite(f);
        return; // 404 and every other failure: silent
      }
      // The first page now says seen; the badge follows through the cache.
      await _reads.refresh(
        id,
        notificationsPath,
        query: _query(null),
        force: true,
      );
    } on Object {
      // Best effort: marking seen never shows an error.
    }
  }

  /// `createdAt` descending, then `id` descending (the server's order).
  /// Money never shows on a key that is not a parent key.
  static bool _shown(_Feed f, FamilyNotification n) =>
      n.kind != FamilyNotificationKind.paymentRecorded ||
      f.entry.scope == FamilyScope.parent;

  /// P4-403 for a write: the code may have been re-issued with the other scope.
  Future<void> _recheckWrite(_Feed f) async {
    try {
      await _recheck(f.entry.entryId);
    } on Object {
      // Counts as unchanged.
    }
  }

  static int _compare(InboxItem a, InboxItem b) {
    final ta = DateTime.tryParse(a.n.createdAt);
    final tb = DateTime.tryParse(b.n.createdAt);
    final c = (ta != null && tb != null)
        ? tb.compareTo(ta)
        : b.n.createdAt.compareTo(a.n.createdAt);
    return c != 0 ? c : b.n.id.compareTo(a.n.id);
  }

  void _publish() {
    final tagged = <(InboxItem, int)>[];
    var unseen = 0;
    var hasMore = false;
    var refreshing = false;
    var loaded = true;
    var rechecking = false;
    var loadingMore = false;
    FamilyReadError? error;
    DateTime? fetchedAt;
    for (final f in _feeds) {
      final first = f.pages.first;
      if (first == null) {
        loaded = false;
        continue;
      }
      unseen += first.data?.unseen ?? 0;
      refreshing = refreshing || first.refreshing;
      rechecking = rechecking || f.follow.rechecking;
      if (first.data != null) {
        final at = first.fetchedAt;
        if (at != null && (fetchedAt == null || at.isBefore(fetchedAt))) {
          fetchedAt = at;
        }
      }
      final e = first.error;
      if (error == null &&
          e != null &&
          e.kind != FamilyReadErrorKind.unauthorized) {
        error = e;
      }
      final last = f.pages.last;
      loadingMore = loadingMore || (f.pages.length > 1 && last == null);
      hasMore = hasMore || (last?.data?.next != null);
      final seen = <String>{};
      for (final p in f.pages) {
        for (final n in p?.data?.items ?? const <FamilyNotification>[]) {
          if (!_shown(f, n)) continue;
          if (seen.add(n.id)) {
            tagged.add((
              InboxItem(n, f.entry, fresh: f.fresh.contains(n.id)),
              f.index,
            ));
          }
        }
      }
    }
    tagged.sort((a, b) {
      final c = _compare(a.$1, b.$1);
      return c != 0 ? c : a.$2.compareTo(b.$2);
    });
    emit(
      NotificationsState(
        items: [for (final t in tagged) t.$1],
        unseen: unseen,
        hasMore: hasMore,
        loadingMore: loadingMore,
        refreshing: refreshing,
        loaded: loaded,
        rechecking: rechecking,
        keyCount: _feeds.length,
        fetchedAt: fetchedAt,
        error: error,
      ),
    );
  }

  /// The next page of every key that has one: `before` is that key's last
  /// item id, unchanged.
  void loadMore() {
    if (isClosed) return;
    for (final f in _feeds) {
      final i = f.pages.length - 1;
      final last = f.pages[i];
      final data = last?.data;
      if (data == null) {
        if (i > 0 && last?.error != null) {
          unawaited(
            _reads
                .refresh(
                  f.entry.entryId,
                  notificationsPath,
                  query: _query(f.cursors[i]),
                  force: true,
                )
                .catchError((Object _) {}),
          );
        }
        continue;
      }
      if (data.next == null) continue;
      final before = data.items.isEmpty ? data.next! : data.items.last.id;
      final next = f.pages.length;
      f.cursors.add(before);
      f.pages.add(null);
      f.subs.add(
        _reads
            .watch<NotificationPage>(
              f.entry.entryId,
              notificationsPath,
              NotificationPage.fromJson,
              query: _query(before),
            )
            .listen((c) => _onPage(f, next, c)),
      );
    }
    _publish();
  }

  /// Pull to refresh: back to the first page of every key, bypassing the 10 s
  /// coalescing.
  Future<void> refresh() async {
    for (final f in _feeds) {
      for (final s in f.subs.skip(1)) {
        unawaited(s.cancel());
      }
      if (f.subs.length > 1) f.subs.removeRange(1, f.subs.length);
      if (f.pages.length > 1) f.pages.removeRange(1, f.pages.length);
      if (f.cursors.length > 1) f.cursors.removeRange(1, f.cursors.length);
    }
    if (!isClosed) _publish();
    await Future.wait([
      for (final f in _feeds.toList())
        _reads
            .refresh(
              f.entry.entryId,
              notificationsPath,
              query: _query(null),
              force: true,
            )
            .catchError((Object _) {}),
    ]);
  }

  @override
  Future<void> close() async {
    await _droppedSub?.cancel();
    for (final f in _feeds) {
      for (final s in f.subs) {
        await s.cancel();
      }
    }
    return super.close();
  }
}

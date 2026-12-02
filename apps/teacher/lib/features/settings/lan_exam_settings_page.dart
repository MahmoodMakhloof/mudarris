import 'package:flutter/material.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';

import 'settings_widgets.dart';

/// What the LAN secret page needs; [ExamFilesLanSecretSource] is the real one.
abstract interface class LanSecretSource {
  /// The current secret version (the secret itself is never shown here).
  Future<int> currentVersion();

  /// Rotates the secret and returns the new version.
  Future<int> rotate();
}

class ExamFilesLanSecretSource implements LanSecretSource {
  ExamFilesLanSecretSource(this._api);

  final ExamFilesApi _api;

  @override
  Future<int> currentVersion() async => (await _api.lanSecret()).current.version;

  @override
  Future<int> rotate() async => (await _api.rotateLanSecret()).current.version;
}

String _errorText(Object e) => switch (e) {
  ApiException(:final code) => errorMessageAr(code),
  NetworkException() => 'يحتاج اتصال بالإنترنت',
  _ => kGenericErrorAr,
};

/// The exam LAN secret: current version and a rotate button (`manage_settings`).
class LanExamSettingsPage extends StatefulWidget {
  const LanExamSettingsPage({super.key, required this.source});

  /// Null while there is no network layer (the page then says so).
  final LanSecretSource? source;

  @override
  State<LanExamSettingsPage> createState() => _LanExamSettingsPageState();
}

class _LanExamSettingsPageState extends State<LanExamSettingsPage> {
  int? _version;
  String? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final s = widget.source;
    if (s == null) return;
    try {
      final v = await s.currentVersion();
      if (mounted) setState(() => _version = v);
    } on Object catch (e) {
      if (mounted) setState(() => _error = _errorText(e));
    }
  }

  Future<void> _rotate() async {
    final s = widget.source;
    if (s == null) return;
    final ok = await showMdDialog<bool>(
      context,
      title: 'تغيير سر الشبكة',
      body: 'هيتم إنشاء سر جديد لشبكة الامتحانات المحلية. لو في امتحان شغّال على الشبكة، خلّصه الأول.',
      actions: [
        MdButton(
          label: 'إلغاء',
          kind: MdButtonKind.ghost,
          onPressed: () => Navigator.of(context, rootNavigator: true).pop(false),
        ),
        MdButton(
          label: 'تغيير السر',
          onPressed: () => Navigator.of(context, rootNavigator: true).pop(true),
        ),
      ],
    );
    if (ok != true || !mounted) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final v = await s.rotate();
      if (mounted) setState(() => _version = v);
    } on Object catch (e) {
      if (mounted) setState(() => _error = _errorText(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    final offline = widget.source == null;
    return SettingsScaffold(
      title: 'سر شبكة الامتحانات',
      child: FormList(
        children: [
          Text(
            'السر ده بيأمّن الامتحانات اللي بتتشغل على الشبكة المحلية بدون إنترنت.',
            style: MdType.body.copyWith(color: c.textMuted),
          ),
          MdListRow(
            title: 'النسخة الحالية',
            trailing: Text(
              _version == null ? '—' : '$_version',
              key: const Key('lanVersion'),
              style: MdType.bodyStrong.copyWith(color: c.text),
            ),
          ),
          if (_error != null)
            Text(_error!, style: MdType.bodyS.copyWith(color: c.warn)),
          MdButton(
            key: const Key('rotate'),
            label: 'تغيير السر',
            kind: MdButtonKind.secondary,
            loading: _busy,
            onPressed: offline || _busy ? null : _rotate,
            expand: true,
          ),
        ],
      ),
    );
  }
}

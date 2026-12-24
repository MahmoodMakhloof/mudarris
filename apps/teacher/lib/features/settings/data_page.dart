import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';
import 'package:share_plus/share_plus.dart';

import '../../app/permission_gate.dart';
import '../../core/day_label.dart';
import 'settings_widgets.dart';

typedef ShareFile = Future<void> Function(Uint8List bytes, String name);

/// The phone's own sheet: Drive, WhatsApp, a mail to himself, or the phone's files.
Future<void> shareFile(Uint8List bytes, String name) => SharePlus.instance
    .share(
      ShareParams(
        files: [
          XFile.fromData(
            bytes,
            mimeType:
                'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
          ),
        ],
        fileNameOverrides: [name],
      ),
    )
    .then((_) {});

String _errorText(Object e) => switch (e) {
  ApiException(:final code) => errorMessageAr(code),
  NetworkException() => 'محتاج إنترنت. افتح النت وجرّب تاني.',
  _ => kGenericErrorAr,
};

/// «بياناتك»: a copy of everything the teacher keeps here (`manage_backup`), and, for the owner, asking for it to be erased.
class DataPage extends StatefulWidget {
  const DataPage({
    super.key,
    required this.account,
    this.share = shareFile,
    this.today,
  });

  /// Null while there is no network layer.
  final AccountApi? account;
  final ShareFile share;

  /// `2026-12-24`, for the file's name; the phone's own day when null.
  final String? today;

  @override
  State<DataPage> createState() => _DataPageState();
}

class _DataPageState extends State<DataPage> {
  DateTime? _asked;
  bool _known = false;
  bool _exporting = false;
  bool _asking = false;
  String? _exportError;
  String? _eraseError;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    if (!mounted || widget.account == null || !context.canNow(kOwnerOnly)) {
      return;
    }
    try {
      final at = await widget.account!.erasureRequestedAt();
      if (mounted) {
        setState(() {
          _asked = at;
          _known = true;
          _eraseError = null;
        });
      }
    } on Object catch (e) {
      if (mounted) setState(() => _eraseError = _errorText(e));
    }
  }

  Future<void> _export() async {
    setState(() {
      _exporting = true;
      _exportError = null;
    });
    try {
      final file = await widget.account!.export();
      final now = DateTime.now();
      String two(int n) => '$n'.padLeft(2, '0');
      final day =
          widget.today ?? '${now.year}-${two(now.month)}-${two(now.day)}';
      await widget.share(file, 'mudarris-$day.xlsx');
    } on Object catch (e) {
      if (mounted) setState(() => _exportError = _errorText(e));
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  Future<void> _ask() async {
    final at = await showDialog<DateTime>(
      context: context,
      barrierColor: MdColors.of(context).scrim,
      builder: (_) => Dialog(
        backgroundColor: Colors.transparent,
        elevation: 0,
        insetPadding: const EdgeInsets.all(MdSpace.s6),
        child: _AskErasure(account: widget.account!),
      ),
    );
    if (at != null && mounted) setState(() => _asked = at);
  }

  Future<void> _withdraw() async {
    setState(() {
      _asking = true;
      _eraseError = null;
    });
    try {
      await widget.account!.withdrawErasure();
      if (mounted) setState(() => _asked = null);
    } on Object catch (e) {
      if (mounted) setState(() => _eraseError = _errorText(e));
    } finally {
      if (mounted) setState(() => _asking = false);
    }
  }

  Widget _error(String text) => Padding(
    padding: const EdgeInsetsDirectional.only(top: MdSpace.s2),
    child: Text(
      text,
      style: MdType.bodyS.copyWith(color: MdColors.of(context).warn),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    final title = MdType.titleM.copyWith(color: c.text);
    final body = MdType.body.copyWith(color: c.textMuted);
    final asked = _asked?.toLocal();
    return Scaffold(
      appBar: const MdAppBar(title: 'بياناتك', section: MdSection.info),
      body: PermissionGate(
        perm: kManageBackup,
        child: FormList(
          children: [
            MdCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text('نسخة من بياناتك', style: title),
                  const SizedBox(height: MdSpace.s1),
                  Text(
                    'ملف Excel فيه كل اللي سجّلته: الطلاب والمجموعات والحضور والفواتير والمدفوعات والامتحانات والأسئلة. فيه أرقام أولياء الأمور، فخلّيه في مكان محدش غيرك يوصله.',
                    style: body,
                  ),
                  if (_exportError != null) _error(_exportError!),
                  const SizedBox(height: MdSpace.s3),
                  MdButton(
                    key: const Key('export'),
                    label: 'نزّل النسخة',
                    icon: Icons.file_download_outlined,
                    kind: MdButtonKind.secondary,
                    expand: true,
                    loading: _exporting,
                    onPressed: widget.account == null || _exporting
                        ? null
                        : _export,
                  ),
                ],
              ),
            ),
            if (context.can(kOwnerOnly))
              MdCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text('مسح حسابك', style: title),
                    const SizedBox(height: MdSpace.s1),
                    Text(
                      asked == null
                          ? 'كل اللي سجّلته بيتمسح: الطلاب والحضور والفلوس والامتحانات والأسئلة، ودخولك إنت ومساعدينك. مفيش رجوع، فنزّل نسختك الأول.'
                          : 'طلبك وصل يوم ${asked.day} ${kMonthsAr[asked.month - 1]}. لحد ما يتنفّذ حسابك شغال، وتقدر ترجع فيه.',
                      key: const Key('erasureState'),
                      style: body,
                    ),
                    if (_eraseError != null) _error(_eraseError!),
                    const SizedBox(height: MdSpace.s3),
                    asked == null
                        ? MdButton(
                            key: const Key('askErasure'),
                            label: 'اطلب مسح الحساب',
                            kind: MdButtonKind.danger,
                            expand: true,
                            onPressed: _known ? _ask : null,
                          )
                        : MdButton(
                            key: const Key('withdrawErasure'),
                            label: 'ارجع في الطلب',
                            kind: MdButtonKind.secondary,
                            expand: true,
                            loading: _asking,
                            onPressed: _asking ? null : _withdraw,
                          ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// The password once more: a phone somebody left open is not its owner. Closes with the day of the request.
class _AskErasure extends StatefulWidget {
  const _AskErasure({required this.account});

  final AccountApi account;

  @override
  State<_AskErasure> createState() => _AskErasureState();
}

class _AskErasureState extends State<_AskErasure> {
  final _password = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _password.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    if (_password.text.isEmpty) {
      setState(() => _error = 'اكتب كلمة السر.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final at = await widget.account.requestErasure(_password.text);
      if (mounted) Navigator.of(context).pop(at);
    } on Object catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = _errorText(e);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    child: MdDialog(
      title: 'تطلب مسح حسابك؟',
      body: 'اكتب كلمة السر عشان نتأكد إن ده إنت.',
      content: MdTextField(
        key: const Key('erasurePassword'),
        label: 'كلمة السر',
        controller: _password,
        error: _error,
        obscure: true,
        enabled: !_busy,
        textDirection: TextDirection.ltr,
        onSubmitted: (_) => _send(),
      ),
      actions: [
        MdButton(
          label: 'إلغاء',
          kind: MdButtonKind.ghost,
          onPressed: _busy ? null : () => Navigator.of(context).pop(),
        ),
        MdButton(
          key: const Key('sendErasure'),
          label: 'ابعت الطلب',
          kind: MdButtonKind.danger,
          loading: _busy,
          onPressed: _busy ? null : _send,
        ),
      ],
    ),
  );
}

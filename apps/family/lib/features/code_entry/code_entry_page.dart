import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:mudarris_design/mudarris_design.dart';

import '../../l10n/gen/app_localizations.dart';
import 'code_formatter.dart';
import 'redeem_cubit.dart';
import 'scan_page.dart';

/// Type or scan an access code. Expects a [RedeemCubit] above it.
class CodeEntryPage extends StatefulWidget {
  const CodeEntryPage({super.key, this.scannerBuilder});

  /// Opens the scanner; null uses the camera [ScanPage]. Tests pass a stub.
  final WidgetBuilder? scannerBuilder;

  @override
  State<CodeEntryPage> createState() => _CodeEntryPageState();
}

class _CodeEntryPageState extends State<CodeEntryPage> {
  final _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  String _message(AppLocalizations l, RedeemError e) => switch (e) {
    RedeemError.invalidFormat => l.codeErrInvalid,
    RedeemError.cardCode => l.codeErrCard,
    RedeemError.wrongCode => l.codeErrWrong,
    RedeemError.rateLimited => l.codeErrRate,
    RedeemError.network => l.codeErrNetwork,
    RedeemError.unknown => l.codeErrUnknown,
  };

  Future<void> _scan() async {
    final cubit = context.read<RedeemCubit>();
    final payload = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        builder: widget.scannerBuilder ?? (_) => const ScanPage(),
      ),
    );
    if (!mounted) return;
    if (payload != null) await cubit.submit(payload);
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return BlocConsumer<RedeemCubit, RedeemState>(
      listenWhen: (a, b) =>
          a.status != b.status && b.status == RedeemStatus.success,
      listener: (context, s) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(l.codeAdded(s.studentName!, s.tenantName!))),
        );
        context.go('/child/${s.groupId}?entry=${s.entryId}');
      },
      builder: (context, s) {
        final error = s.status == RedeemStatus.failure && s.error != null
            ? _message(l, s.error!)
            : null;
        return Scaffold(
          appBar: MdAppBar(title: l.codeEntryTitle),
          body: SafeArea(
            child: ListView(
              padding: const EdgeInsetsDirectional.all(MdSpace.s5),
              children: [
                MdTextField(
                  label: l.codeFieldLabel,
                  hint: l.codeFieldHint,
                  controller: _controller,
                  error: error,
                  textDirection: TextDirection.ltr,
                  keyboardType: TextInputType.visiblePassword,
                  inputFormatters: const [AccessCodeFormatter()],
                  textInputAction: TextInputAction.done,
                  autofocus: true,
                  onSubmitted: (v) => context.read<RedeemCubit>().submit(v),
                ),
                const SizedBox(height: MdSpace.s5),
                MdButton(
                  label: l.codeSubmit,
                  expand: true,
                  loading: s.busy,
                  onPressed: s.canSubmit
                      ? () =>
                            context.read<RedeemCubit>().submit(_controller.text)
                      : null,
                ),
                const SizedBox(height: MdSpace.s3),
                MdButton(
                  label: l.codeScan,
                  expand: true,
                  kind: MdButtonKind.ghost,
                  icon: Icons.qr_code_scanner,
                  onPressed: s.canSubmit ? _scan : null,
                ),
                const SizedBox(height: MdSpace.s4),
                Text(
                  l.codeWhere,
                  style: MdType.body.copyWith(
                    color: MdColors.of(context).textMuted,
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

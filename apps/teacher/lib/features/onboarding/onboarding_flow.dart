import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';

import '../../app/permission_gate.dart';
import '../../data/repos/profile_repository.dart';
import '../auth/auth_cubit.dart';
import '../settings/billing_form.dart';
import '../settings/logout_flow.dart';
import '../settings/profile_validation.dart';
import '../settings/settings_widgets.dart';

/// First run of the owner: name and honorific, subjects and grades, billing
/// defaults. Finishes with ONE `profile.patch` holding every field.
class OnboardingFlow extends StatefulWidget {
  const OnboardingFlow({
    super.key,
    required this.profile,
    required this.onDone,
    this.onLogout,
  });

  final ProfileAccess profile;
  final VoidCallback onDone;

  /// An escape from the flow (the gate passes the logout flow).
  final VoidCallback? onLogout;

  @override
  State<OnboardingFlow> createState() => _OnboardingFlowState();
}

class _OnboardingFlowState extends State<OnboardingFlow> {
  final _name = TextEditingController();
  final _billing = BillingForm.defaults();
  Honorific _honorific = Honorific.ustaz;
  List<String> _subjects = [];
  List<String> _grades = [];
  int _step = 0;
  String? _nameError;
  String? _subjectsError;
  String? _saveError;
  bool _saving = false;
  StreamSubscription<TeacherProfileRow?>? _sub;
  bool _seeded = false;

  @override
  void initState() {
    super.initState();
    // Start from what the server created at signup (the name, never empty).
    _sub = widget.profile.watch().listen((p) {
      if (p == null || _seeded || !mounted) return;
      _seeded = true;
      setState(() {
        if (_name.text.isEmpty) _name.text = p.displayName;
        if (p.honorific != Honorific.unknown) _honorific = p.honorific;
      });
    }, onError: (Object _) {});
  }

  @override
  void dispose() {
    _sub?.cancel();
    _name.dispose();
    _billing.dispose();
    super.dispose();
  }

  void _next() {
    if (_step == 0) {
      final err = validateDisplayName(_name.text);
      setState(() => _nameError = err);
      if (err != null) return;
    } else if (_step == 1) {
      if (_subjects.isEmpty) {
        setState(() => _subjectsError = 'أضف مادة واحدة على الأقل');
        return;
      }
      setState(() => _subjectsError = null);
    }
    setState(() => _step++);
  }

  Future<void> _finish() async {
    final billing = _billing.validate();
    if (billing == null) return;
    setState(() {
      _saving = true;
      _saveError = null;
    });
    try {
      await widget.profile.patch({
        'displayName': _name.text.trim(),
        'honorific': _honorific.wire,
        'gender': genderOf(_honorific).wire,
        'subjects': _subjects,
        'gradesTaught': _grades,
        ...billing,
      });
      if (mounted) widget.onDone();
    } on Object {
      if (mounted) {
        setState(() => _saveError = 'تعذّر الحفظ. راجع البيانات وحاول مرة أخرى.');
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Widget _stepBody(BuildContext context) => switch (_step) {
    0 => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        MdTextField(
          key: const Key('displayName'),
          label: 'الاسم',
          controller: _name,
          error: _nameError,
        ),
        const SizedBox(height: MdSpace.s4),
        const SectionTitle('اللقب'),
        const SizedBox(height: MdSpace.s2),
        HonorificPicker(
          value: _honorific,
          onChanged: (h) => setState(() => _honorific = h),
        ),
      ],
    ),
    1 => SubjectsGradesEditor(
      subjects: _subjects,
      grades: _grades,
      subjectsError: _subjectsError,
      onChanged: (s, g) {
        _subjects = s;
        _grades = g;
        if (s.isNotEmpty && _subjectsError != null) {
          setState(() => _subjectsError = null);
        }
      },
    ),
    _ => BillingFields(form: _billing),
  };

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    final last = _step == 2;
    return Scaffold(
      appBar: AppBar(
        title: const Text('إعداد حسابك'),
        automaticallyImplyLeading: false,
        actions: [
          if (widget.onLogout != null)
            TextButton(
              key: const Key('onboardingLogout'),
              onPressed: _saving ? null : widget.onLogout,
              child: const Text('تسجيل الخروج'),
            ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsetsDirectional.fromSTEB(
                MdSpace.s4,
                MdSpace.s4,
                MdSpace.s4,
                0,
              ),
              child: Align(
                alignment: AlignmentDirectional.centerStart,
                child: Text(
                  'الخطوة ${_step + 1} من 3',
                  style: MdType.bodyS.copyWith(color: c.textMuted),
                ),
              ),
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsetsDirectional.all(MdSpace.s4),
                children: [_stepBody(context)],
              ),
            ),
            if (_saveError != null)
              Padding(
                padding: const EdgeInsetsDirectional.symmetric(horizontal: MdSpace.s4),
                child: Text(_saveError!, style: MdType.bodyS.copyWith(color: c.warn)),
              ),
            Padding(
              padding: const EdgeInsetsDirectional.all(MdSpace.s4),
              child: Row(
                children: [
                  if (_step > 0) ...[
                    MdButton(
                      key: const Key('onboardingBack'),
                      label: 'رجوع',
                      kind: MdButtonKind.ghost,
                      onPressed: _saving ? null : () => setState(() => _step--),
                    ),
                    const SizedBox(width: MdSpace.s2),
                  ],
                  Expanded(
                    child: MdButton(
                      key: Key(last ? 'onboardingFinish' : 'onboardingNext'),
                      label: last ? 'إنهاء' : 'التالي',
                      expand: true,
                      loading: _saving,
                      onPressed: _saving ? null : (last ? _finish : _next),
                    ),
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

/// Shows [OnboardingFlow] instead of [child] for the owner while the profile has
/// no subjects (first login). Everyone else, and a profile not pulled yet, get
/// [child]; a missing [profile] source fails open to the app.
class OnboardingGate extends StatefulWidget {
  const OnboardingGate({super.key, required this.profile, required this.child});

  final ProfileAccess? profile;
  final Widget child;

  @override
  State<OnboardingGate> createState() => _OnboardingGateState();
}

class _OnboardingGateState extends State<OnboardingGate> {
  Stream<TeacherProfileRow?>? _stream;
  ProfileAccess? _for;

  @override
  Widget build(BuildContext context) {
    final p = widget.profile;
    final claims = claimsOf(context.watch<AuthCubit>().state);
    if (p == null || claims == null || claims.role != 'owner') {
      return widget.child;
    }
    if (!identical(_for, p)) {
      _for = p;
      _stream = p.watch();
    }
    return StreamBuilder<TeacherProfileRow?>(
      stream: _stream,
      builder: (context, snap) {
        if (snap.connectionState == ConnectionState.waiting && !snap.hasData) {
          return const SizedBox.shrink();
        }
        final row = snap.data;
        if (row != null && row.subjects.isEmpty) {
          return OnboardingFlow(
            profile: p,
            onDone: () {},
            onLogout: () => showLogoutFlow(context),
          );
        }
        return widget.child;
      },
    );
  }
}

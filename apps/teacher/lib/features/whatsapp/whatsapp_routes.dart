/// المزيد > رسائل واتساب. The section owns `send_whatsapp`; the pages nested
/// under it are matched by prefix in `_moreRedirect` and held to the same
/// permission (an unknown nested page goes back to the section page).
const kWhatsAppRoute = '/more/whatsapp';
const kWhatsAppPermission = 'send_whatsapp';

/// The texts of the messages.
const kWhatsAppTemplatesRoute = '$kWhatsAppRoute/templates';

/// One message to many parents, one tap each.
const kWhatsAppSendRoute = '$kWhatsAppRoute/send';

const Map<String, String> kWhatsAppNestedRoutes = {
  kWhatsAppTemplatesRoute: kWhatsAppPermission,
  kWhatsAppSendRoute: kWhatsAppPermission,
};

/// Who a round of messages goes to.
enum SendTo {
  /// The parents of a day's absent students.
  absent('view_attendance'),

  /// The parents of the ones who did not do a day's homework.
  homework('view_homework'),

  /// The parents of those who still owe something.
  owing('view_invoices'),

  /// Every parent in a group.
  group('view_students'),

  /// Every parent of an exam's students, with their mark.
  results('view_results'),

  /// Every parent, with their child's month: attendance, homework, marks and what is left to pay.
  report('view_results'),

  /// Every parent, with the code that opens the family app.
  codes('manage_access_codes'),

  /// The guardians who have not agreed to the student's data being kept, with the page where they do.
  consent('manage_access_codes');

  const SendTo(this.perm);

  /// What the sender may see, on top of `send_whatsapp`.
  final String perm;
}

String sendRoute(
  SendTo to, {
  String? groupId,
  String? date,
  String? examId,
  String? month,
}) => Uri(
  path: kWhatsAppSendRoute,
  queryParameters: {
    'to': to.name,
    'group': ?groupId,
    'date': ?date,
    'exam': ?examId,
    'month': ?month,
  },
).toString();

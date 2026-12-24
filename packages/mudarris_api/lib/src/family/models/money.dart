import '../../core/money.dart';
import 'family_json.dart';

enum FamilyInvoiceStatus implements WireEnum {
  pending('pending'),
  partial('partial'),
  paid('paid'),
  cancelled('cancelled'),
  overdue('overdue'),
  unknown('');

  const FamilyInvoiceStatus(this.wire);
  @override
  final String wire;
}

enum FamilyInvoiceMode implements WireEnum {
  monthly('monthly'),
  perSession('per_session'),
  unknown('');

  const FamilyInvoiceMode(this.wire);
  @override
  final String wire;
}

enum FamilyCancelReason implements WireEnum {
  manual('manual'),
  holiday('holiday'),
  noSessions('no_sessions'),
  unknown('');

  const FamilyCancelReason(this.wire);
  @override
  final String wire;
}

enum FamilyPaymentKind implements WireEnum {
  payment('payment'),
  creditApplied('credit_applied'),
  refund('refund'),
  unknown('');

  const FamilyPaymentKind(this.wire);
  @override
  final String wire;
}

enum FamilyPaymentMethod implements WireEnum {
  cash('cash'),
  instapay('instapay'),
  wallet('wallet'),
  other('other'),
  unknown('');

  const FamilyPaymentMethod(this.wire);
  @override
  final String wire;
}

Money _m(Object? v) => Money.parse(v as String);

/// Something added to a month under a name: a booklet, a book.
typedef FamilyExtra = ({String title, Money amount});

class FamilyInvoice {
  FamilyInvoice.fromJson(Map<String, dynamic> j)
    : id = j['id'] as String,
      month = j['month'] as String,
      status = decodeEnum(
        FamilyInvoiceStatus.values,
        j['status'],
        FamilyInvoiceStatus.unknown,
      ),
      statusRaw = j['status'] as String? ?? '',
      mode = decodeEnum(
        FamilyInvoiceMode.values,
        j['mode'],
        FamilyInvoiceMode.unknown,
      ),
      sessionCount = (j['sessionCount'] as num?)?.toInt(),
      gross = _m(j['gross']),
      discount = _m(j['discount']),
      adjustmentsTotal = _m(j['adjustmentsTotal']),
      extras = mapList(
        j['extras'] ?? const <Object?>[],
        (x) => (title: x['title'] as String, amount: _m(x['amount'])),
      ),
      net = _m(j['net']),
      paid = _m(j['paid']),
      remaining = _m(j['remaining']),
      dueOn = j['dueOn'] as String,
      payBy = j['payBy'] as String,
      cancelReason = decodeEnumOrNull(
        FamilyCancelReason.values,
        j['cancelReason'],
        FamilyCancelReason.unknown,
      );
  final String id;
  final String month;
  final FamilyInvoiceStatus status;
  final String statusRaw;
  final FamilyInvoiceMode mode;
  final int? sessionCount;
  final Money gross;
  final Money discount;
  final Money adjustmentsTotal;

  /// Oldest first; their sum is inside [adjustmentsTotal].
  final List<FamilyExtra> extras;
  final Money net;
  final Money paid;
  final Money remaining;
  final String dueOn;

  /// Last day before the invoice is overdue (server computed).
  final String payBy;
  final FamilyCancelReason? cancelReason;
}

class FamilyPayment {
  FamilyPayment.fromJson(Map<String, dynamic> j)
    : id = j['id'] as String,
      kind = decodeEnum(
        FamilyPaymentKind.values,
        j['kind'],
        FamilyPaymentKind.unknown,
      ),
      month = j['month'] as String?,
      amount = _m(j['amount']),
      method = decodeEnumOrNull(
        FamilyPaymentMethod.values,
        j['method'],
        FamilyPaymentMethod.unknown,
      ),
      paidOn = j['paidOn'] as String;
  final String id;
  final FamilyPaymentKind kind;
  final String? month;
  final Money amount;
  final FamilyPaymentMethod? method;
  final String paidOn;
}

/// Where the teacher takes transfers. At least one of the two is set.
class PayTo {
  const PayTo({this.wallet, this.instapay});

  PayTo.fromJson(Map<String, dynamic> j)
    : wallet = j['wallet'] as String?,
      instapay = j['instapay'] as String?;

  /// An Egyptian mobile: Vodafone Cash and the like.
  final String? wallet;

  /// `ahmed@instapay`, an Egyptian mobile, or a link `https://ipn.eg/...`.
  final String? instapay;
}

/// `GET /family/money` (parent scope only).
class MoneyView {
  MoneyView.fromJson(Map<String, dynamic> j)
    : today = j['today'] as String,
      creditBalance = _m(j['creditBalance']),
      classesLeft = (j['classesLeft'] as num?)?.toInt(),
      outstandingTotal = _m(j['outstandingTotal']),
      payTo = j['payTo'] == null ? null : PayTo.fromJson(jsonMap(j['payTo'])),
      invoices = mapList(j['invoices'], FamilyInvoice.fromJson),
      payments = mapList(j['payments'], FamilyPayment.fromJson);
  final String today;

  /// Paid ahead; the server takes it off what comes next.
  final Money creditBalance;

  /// How many classes that covers, for who pays by the class; null for everybody else.
  final int? classesLeft;
  final Money outstandingTotal;

  /// Null when the teacher named nothing.
  final PayTo? payTo;
  final List<FamilyInvoice> invoices;
  final List<FamilyPayment> payments;
}

/// Where the teacher takes transfers, as a message says it: `محفظة 01012345678، أو إنستاباي ahmed@instapay`. Empty when he
/// named nothing.
String payToAr({String? wallet, String? instapay}) => [
  if (wallet != null) 'محفظة $wallet',
  if (instapay != null) 'إنستاباي $instapay',
].join('، أو ');

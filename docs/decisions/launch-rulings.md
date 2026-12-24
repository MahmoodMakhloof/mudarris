# Getting ready for real teachers (2026-12-24): rulings

The owner asked for everything that can be done before launch without a server or an account in his name. Both release apps were
walked through on virtual phones against a server made by `mudarris setup`, and what the data law asks for was built. The rules
below say what was decided on the way. Each ruling ends with what it costs if it is wrong.

- **L-WALK.** What only the built app can show is walked on every change of the apps: a virtual Android 7 and 15, a real server, a
  teacher, a student without the app and a parent (`apps/tool/device/scenario.py`, workflow `device`). The walk goes by what is
  written on the screen, so a changed label changes the walk too. It found what no other test had: the parents' app asked for the
  code at every start, a student who handed in looked disconnected, the card's code opened a page that did not exist, a sheet's
  button lay under the phone's own. Cost if wrong: minutes on GitHub.
- **L-LINK.** The family's code on a printed card opens `/p#<code>`, short so that the QR stays readable, and the link in a message
  `/parent#<code>`; both are the same page, which works without the app. What stands after `#` never reaches the server or its
  logs. Cost if wrong: cards printed again.
- **L-CONSENT.** The guardian's consent is a text with a version and a switch in `/admin/consent`, off until the owner turns it on.
  Nobody is locked out while it is missing: the teacher sees who has not answered and sends him the link, or records a signed
  paper. A consent is only ever added to, never edited. Whether a student without one may stay is for the lawyer to say. Cost if
  wrong: a rule on top of the rows that are there.
- **L-ERASE.** Hiding and erasing are two things. «حذف» takes a student off the lists as before; «امسح بياناته نهائيًا» makes the
  name, the numbers, the marks and the codes go from the server and from every phone, and only the owner of the account can.
  Money stays, without a name, because the teacher's accounts have to add up. Cost if wrong: what was erased does not come back.
- **L-LEAVE.** A teacher asks to be erased from his app, with his password, and can take it back; the platform's owner carries it
  out with `mudarris erase-teacher`, on the server, after talking to him. The API cannot do it, so a stolen password or a fault in
  it cannot either. Cost if wrong: a button in `/admin`.
- **L-RESTORE.** A backup still holds whoever was erased after it was made. The list of erased ids is kept outside of what a restore
  replaces, and `mudarris restore` erases them again. Backups themselves are forgotten after eight weeks. Cost if wrong: somebody
  who asked to go comes back.
- **L-COPY.** Everything a teacher keeps can be taken out as one Excel file, from the app, by the owner or whoever he lets
  (`manage_backup`). It is written by our own small writer: numbers stay numbers, and a phone number keeps its zero. Cost if
  wrong: a library.
- **L-SAY.** `/privacy` and `/terms` say only what the system does, and tests hold their numbers (days, sizes, companies) to the
  code. Both carry «مسودة» until the owner's name, address and the server's country are in, and a test refuses to drop the mark
  before that. Cost if wrong: words, with a lawyer.
- **L-DAYS.** Days left are counted as people count them: a trial of 30 days says 30 on its first day and «آخر يوم» on its last,
  by Cairo's calendar, the same in the app, the mails and the admin pages. Cost if wrong: `daysLeftUntil`.
- **L-DIRECTION.** A question is read in the direction it is written in, whatever the language of the phone: English from the left,
  Arabic from the right, one by one, in the bank, on paper and in the exam (`readingDirection`). Cost if wrong: one function.
- **L-VOICE.** The apps, the mails and the notifications speak the Egyptian a teacher speaks: «جرّب تاني» and not «حاول مرة أخرى»,
  «كلمة السر» and not «كلمة المرور», «المدرس» and not «المعلّم», «باقة» and not «خطة», «الموبايل» and not «الجهاز». The WhatsApp texts
  a teacher sends to parents under his own name stay formal; he can change them. Cost if wrong: words.
- **L-NAMES.** People are chosen by name. Whoever may not see the list of assistants is told who can choose the graders; nobody is
  asked to type an id. Cost if wrong: one note on the exam form.
- **L-STRIP.** While an exam runs on the teacher's phone, every other page has the way back to it above the tabs, and a student who
  starts to wait for him turns it amber and shakes the phone once. Cost if wrong: one widget (`ExamStrip`).
- **L-BUTTONS.** From Android 15 the system draws its buttons over the app. Both apps keep a strip for them at the bottom of every
  page (`MdSystemBars`), as every Android before did by itself; the walk on Android 15 had tapped «تمام» and hit the home button.
  Cost if wrong: one widget.
- **L-REACH.** Whoever is stuck finds one page, `/contact`, from the footer of the site and from the settings of both apps. The number
  and the mail on it are the owner's, set in `/admin/contact`, so no installed app carries an old one. Parents read there first that
  marks, absence and money are for their teacher to answer. Cost if wrong: one table with one row (0045).
- **L-CLOSED.** The platform opens before online payments do, and no trial ends until then. So the app neither counts the trial's
  days down nor offers a subscription nobody can pay for: the server says whether payments are open (`paymentsOpen`), and the phone
  remembers its last word, so the home does not jump when the answer comes. Cost if wrong: one field.
- **L-MAIL.** The platform may also open before it can send mail. «نسيت كلمة السر» then says who can help instead of promising a mail
  that is not coming. The answer is the same for every address (`email_off`), so it tells nothing about who has an account. Cost if
  wrong: one status.
- **L-FORGOT.** An assistant who forgot his password asks his teacher, as he would for a key: a new temporary password, shown once,
  sent to the number typed there and then, and the old one ends on every phone. Nobody can do it to the owner of the account, to
  himself, or to somebody who may do more than he may. Cost if wrong: one route.
- **L-MAKER.** Google asks who makes an app before phones install it the usual way, everywhere and from any source within 2027. The
  key's fingerprint is printed when the key is made, and the runbook has both apps registered before the first phone sees them: then
  the fingerprint is all Google wants. Cost if wrong: a teacher who cannot install the app.

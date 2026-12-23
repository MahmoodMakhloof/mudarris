# The teacher's day in fewer taps (2026-12-23): rulings

The owner asked for the teacher app to be easy («we should ease the process for teachers»). Every daily task was walked
through and shortened; the rules below say how, so a new page follows them. Each ruling ends with what it costs if it is
wrong.

- **E-TAP.** What can be tapped is not typed: a class's day, hour, minutes and length, a grade, a subject, an exam's day,
  a discount or an extra charge and its usual reasons. Free text stays for what has no list. Cost if wrong: a field.
- **E-GUESS.** A form opens with the likely answer in it: the only group, what is left as the sum of a payment, an
  exam named after its day, the reminder with the months and the sum when the student owes, the absence notice when they
  are away today. Nothing is saved until the teacher presses the button. Cost if wrong: one default.
- **E-FOLD.** A form asks what it needs and folds the rest under «تفاصيل أكتر»: a group's colour and size, a question's
  lesson and difficulty, an assistant's single permissions, the billing details at first sign-in. Cost if wrong: unfold it.
- **E-REST.** Attendance ends with one tap for everybody not marked, «الباقي غايب» or «الباقي حاضر»; the likelier one is the
  main button. It can be undone from the message that follows. Cost if wrong: the undo.
- **E-NAME.** Anyone is found by writing part of a name, a phone number or a card code, everywhere the same way: the door,
  the roll, homework, invoices, who is paying. Spelling that people mix up (أ and ا, ة and ه, ى and ي) does not matter.
  Cost if wrong: `studentMatches`.
- **E-DOOR.** After a card is scanned the page shows what the student owes and takes the payment there, for whoever may see
  and collect money. Cost if wrong: hide it.
- **E-ROUND.** Messages to several parents are a round: one text, then one tap for each parent, and the app remembers who
  was sent to, also when it is closed in the middle. WhatsApp itself still asks for the send button each time: sending
  without it needs the paid WhatsApp Business service. Cost if wrong: `send_round.dart`.
- **E-LIST.** Students are added by pasting a list, a name and a number a line, as copied from Excel or WhatsApp. The page
  shows what it read before anything is added. Cost if wrong: they are deleted one by one.
- **E-MARKS.** An exam can be marks only: a day, a total, and one mark a student. It has no questions, and the parent sees
  the mark and the rank with nothing said about answers. The total is its own column (`exams.paper_total`, migration
  `0042`), because for every other exam it is the sum of its questions. Cost if wrong: a migration.
- **E-WORDS.** A button says what happens: «إلغاء المدفوع» and not «إعادة فتح الفاتورة», «نزّل 20 ج.م» and not «تأكيد». A dialog
  about cancelling something is left with «رجوع», never with «إلغاء». Names on the wire (`payment.reopen` and the rest) did
  not change. Cost if wrong: words.

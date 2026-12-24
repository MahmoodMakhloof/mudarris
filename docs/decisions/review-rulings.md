# Going over every part (2026-12-24): rulings

The owner asked for each part of the system to be looked at once more, made logical and complete, with one measure: it saves a teacher
time or is really of use to him, and never slows him down. The teacher app, the accounts, the messages, the family app, the website, the
admin panel and the server were gone through in that order. The rules below say what was decided on the way. Each ruling ends with what
it costs if it is wrong.

## Classes and exams

- **V-PAPER.** An exam on paper is printed and marked by the app itself: question papers, answer sheets with circles and a key, then the
  phone held over one sheet after the other. A sheet counts only when two photos agree, and anything unsure (a light mark, two circles, no
  name) is put to the teacher with a picture of the row, never decided for him. It was proven on simulated photos only: it is tried on
  real paper before the website that speaks of it goes live. Cost if wrong: marking by hand, which stays beside it.
- **V-MODELS.** Only an exam that gives everybody the same questions has printed models (أ ب ج د): the family numbers the answers as the
  student's own paper did. Cost if wrong: one check on `exam_result.record_paper`.
- **V-OWN-PAPER.** A family is shown the paper the student had: his order, his numbers, the blanks too. Cost if wrong: one view.
- **V-CLASS-DAY.** What was taught, the homework in words and a change of plan are one row for a group and a day, kept only while it says
  something. Two people can write the topic and the homework, and neither undoes the other or a change of the time. A change is for that
  day alone; the timetable is not touched. Cost if wrong: one table (0047).
- **V-DUE.** A homework nobody marked counts as asked for 14 days; after that it is not «due» any more. Cost if wrong: a number.
- **V-GUEST.** A student who comes to another group's class is marked with that group. The door decides by the timetable, and whenever the
  timetable does not say, he stays with his own: a wrong guess the other way would tell his parents he did not come. Who came to another
  class in place of this one is not waited for here. Cost if wrong: one rule (`hostOf`) and one read (`watchMadeUp`).
- **V-ATTENTION.** Who needs a word with the family is said by fixed rules a teacher would name himself: two classes missed in a row, marks
  that fell by 15 or stay under half, three homeworks of four, two months. «تم» takes him off the list until something new happens. It is
  read from the phone, so it costs the server nothing. Cost if wrong: numbers in one file.

## Money

- **V-DRAWER.** The day is counted by when the money was taken, not by the month it pays, and credit is not cash: the number at the end is
  the notes in the hand. Cost if wrong: one repository.
- **V-EXTRA.** A booklet, a book or a revision class is a named amount on the month's invoice, not an invoice of its own: one thing to pay,
  one receipt, and the parent reads what it is made of. It survives a holiday that cancels the month. Cost if wrong: rows with a title.
- **V-PAY-TO.** Where parents transfer the fees is the owner's alone to write, whatever an assistant may do, because whoever changes it
  changes whose pocket the money goes to. It is logged, and a student's key never shows it. Cost if wrong: one check.
- **V-REMIND.** Fee reminders are off until the teacher turns them on, and four at most. No parent is written to about money in his name
  because of a default. The day's summary carries no money. Cost if wrong: one switch.
- **V-START.** Whoever adds students says which month their fees start with. A list pasted in the second half of a month starts with the
  next one: they paid this one on paper. Cost if wrong: the join date of the students, which can be changed.
- **V-EARLY.** A bill day up to the 15th means he collects at the start of the month, and its invoice is due that day; later means the end
  of the month, due on its last day. The first run asks him which, in those words. Cost if wrong: `dueDay`.
- **V-ADVANCE.** Money over the sum pays for what comes next by itself, the oldest open month first. It used to wait for the teacher to
  press «ادفع من رصيد الطالب», so a family that had paid two months was asked for the second, and every advance payment was put to him as a
  mistake. It is a question only when two people took the same month; until he answers it the money is not spent, for it may not be there.
  Credit he takes off a month by hand stays off. Cost if wrong: `spendCredit` and its list of commands.
- **V-LOT.** A group that pays every 4, 8 or 12 classes is still billed by the class; it only says how many are paid at once. So a price that
  changes, a class marked late or a student who moves in the middle breaks nothing, and «باقي له 5 حصص» is his money over the price of a
  class. A lot that does not divide is rounded down to the piastre, never against the family. Whether a missed class counts is one switch, off
  by default. Cost if wrong: two columns (0056).
- **V-SOON.** A student who is added, moved or priced has his invoice in seconds, not with the next hourly run: a teacher who adds a
  student looks at his account at once. Cost if wrong: one timer.

## People

- **V-ROLES.** The assistant's preset only looks at the money: whoever cannot take a payment has no reason to change or undo one. The
  cashier keeps both, and every undone payment stands in the day with its two names. Both write to parents. Those who are assistants
  already keep what they have. Cost if wrong: two lines of a preset, or a tick for one person.
- **V-WHO.** «مين عمل إيه» shows decisions (a discount, an undone payment, a deleted student), never the day's work: a log of every mark is
  read by nobody. Cost if wrong: a list of actions.
- **V-REGISTER.** A registration is never refused over the group it asks for: the group may have filled or moved meanwhile, and the teacher
  answers. The page says which groups are full, not how many are in them. A group has no limit until he sets one. Cost if wrong: a check
  on the form.

## The platform

- **V-NUMBER.** A teacher's own number is asked for when he signs up, optional, for whoever runs the platform: never on his page, and the
  field and the privacy text say so. Cost if wrong: one column (0053).
- **V-SEEN.** A teacher was last active when he, or somebody of his, did something in the app; not when the server or the admin did. Cost
  if wrong: one function.
- **V-WRITTEN.** «اتكلّمنا معاه» is kept when the admin opens the message, since the server never sees it sent. Cost if wrong: a line of the
  log.
- **V-ONE-RULE.** A big table has the tenant's rule and no other. A second one for the admin is joined to it by OR, and every query of every
  teacher then reads the whole table; the admin reads counts through functions. A test holds it. Cost if wrong: seconds of the server for
  each screen.
- **V-NOW-FIRST.** What is happening now is told before what is told to everybody at one hour: «he arrived» passes the evening's summaries
  and the fees' reminders in the queue. Cost if wrong: one column (0055).
- **V-DRAWN.** Every Arabic word on paper is drawn by the app's own text engine, because the PDF library writes some letters wrong. A guard
  refuses its text widgets. Cost if wrong: larger files.

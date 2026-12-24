#!/usr/bin/env python3
"""Both release apps on a virtual phone, against a real server, the way a teacher, a student and a parent use them.

  scenario.py --teacher <apk> --family <apk> --domain mudarris.localhost --ca <the server's authority> --shots <folder>

The phone is already on (adb sees one). It ends with an error when something is not on the screen, when an app stopped by
itself, or when what it keeps on the phone can be read. The pictures it takes on the way are the other half of the answer:
look at them. What no test can see here: a camera, a second phone on the same Wi-Fi, and WhatsApp.
"""
import argparse
import json
import os
import re
import subprocess
import sys
import time

from phone import Lost, Phone
from server_on_phone import introduce

TEACHER = "online.mudarris.teacher"
FAMILY = "online.mudarris.family"
HERE = os.path.dirname(os.path.abspath(__file__))


def step(text):
    print(f"[{time.strftime('%H:%M:%S')}] {text}", flush=True)


class Walk:
    def __init__(self, phone, args):
        self.p = phone
        self.args = args
        self.email = f"phone{int(time.time())}@example.com"
        self.card = None
        self.codes = {}

    # ---- the teacher

    def sign_up(self):
        p = self.p
        step("a teacher makes an account")
        p.open(TEACHER)
        p.tap("إنشاء حساب جديد", 120)
        p.see("حساب المدرس")
        p.settle()
        for box, value in enumerate(["Sami Adel", self.email, "Strong-pass-2026"]):
            p.write(box, value)
        p.press(p.reach("موافق على الشروط"))
        p.shot("sign-up")
        p.press(p.reach("إنشاء الحساب", kind="Button"))
        p.see("الخطوة 1 من", 90)
        step("and says what he teaches")
        p.shot("start-1")
        p.tap("التالي")
        p.see("الخطوة 2 من")
        p.press(p.reach("رياضيات", exact=True))
        p.press(p.reach("تالتة ثانوي"))
        p.shot("start-2")
        p.tap("التالي")
        p.see("الخطوة 3 من")
        p.tap("ابدأ")
        p.see("الرئيسية", 90)
        p.settle()
        p.shot("home")
        # This server takes no payments, as on the first day of the real one.
        if p.look("اشترك"):
            raise Lost("the home asks for a subscription that nobody can pay for")

    def group(self):
        p = self.p
        step("a group: a day, an hour and a price")
        p.press(p.reach("أنشئ مجموعة", nth=-1))
        p.see("مجموعة جديدة")
        p.press(p.reach("سبت", exact=True))
        p.press(p.reach("5", exact=True))
        p.tap("تمام")
        p.reach("سعر الشهر")
        p.write(0, "250")
        p.shot("group")
        p.press(p.reach("حفظ", exact=True))
        step("«ضيف طلابها» leads to a student in it")
        p.press(p.see("ضيف طلابها", 30))  # It leaves by itself: no time to wait for the page to stand still.
        p.see("طالب جديد")
        p.settle()
        p.write(0, "Omar Tarek")
        p.write(1, "01012345678")
        p.shot("student")
        p.press(p.reach("حفظ", exact=True))
        p.see("مجموعة جديدة", 60, kind="Button")
        p.tap("الطلاب", exact=True)
        p.see("Omar Tarek", 60)
        p.settle()
        p.shot("students")

    def roll_call(self):
        p = self.p
        step("attendance")
        p.tap("المجموعات", exact=True)
        p.press(p.reach("السبت 5:00"))
        p.tap("الحضور", exact=True)
        p.see("Omar Tarek")
        p.settle()
        text = p.see("كود").text
        self.card = re.search(r"كود\s+([0-9A-Z]{4}-?[0-9A-Z]{4})", text).group(1)
        p.tap("حاضر", exact=True, kind="Button")
        p.see("حاضر 1", 30)
        p.shot("roll-call")

    def payment_without_network(self):
        p = self.p
        step("a payment with no network, which goes by itself when it is back")
        p.network(False)
        p.tap("الطلاب", exact=True)
        p.tap("Omar Tarek")
        p.press(p.reach("تحصيل دفعة"))
        p.see("طريقة الدفع")
        p.settle()
        # The server bills a new student within seconds. When his invoice came down before the network went, the sheet opens with what is
        # left of it written in; until then it offers the price. Half the month for who joins from the 15th on, so the sum depends on today.
        price = next((n for n in p.nodes() if re.search("(سعر|نص) الشهر", n.text)), None)
        if price:
            p.press(price)
            p.settle()
        p.shot("payment")
        collect = next((n for n in p.nodes() if re.search(r"تحصيل \d", n.text)), None)
        if not collect:
            raise Lost("no sum is written in to collect, and none is offered")
        p.press(collect)
        p.see("واتساب", 60)
        p.press(p.see("الحسابات", exact=True, nth=0))
        p.settle()
        p.shot("paid-offline")
        p.network(True)
        p.reach("مسدد", times=3, within=90)
        p.shot("paid")

    def restart(self):
        p = self.p
        step("closed and opened: still signed in, everything there")
        p.close(TEACHER)
        p.open(TEACHER)
        p.see("الرئيسية", 120)
        p.tap("الطلاب", exact=True)
        p.see("Omar Tarek", 60)
        p.shot("opened-again")

    def codes_of_the_family(self):
        p = self.p
        step("the family's two codes")
        p.tap("Omar Tarek")
        p.press(p.reach("العائلة", exact=True))
        p.see("كود ولي الأمر", 60)
        p.settle()
        found = re.findall(r"\b[0-9A-Z]{4}-[0-9A-Z]{4}-[0-9A-Z]{4}\b", "\n".join(n.text for n in p.nodes()))
        if len(found) < 2:
            p.swipe_up()
            found += re.findall(r"\b[0-9A-Z]{4}-[0-9A-Z]{4}-[0-9A-Z]{4}\b", "\n".join(n.text for n in p.nodes()))
        found = list(dict.fromkeys(found))
        self.codes = {"parent": found[0], "student": found[1]}
        p.shot("codes")
        p.back()

    def exam(self):
        p = self.p
        step("an exam with a question written on the way")
        p.tap("المزيد", exact=True)
        p.press(p.reach("الامتحانات", exact=True))
        p.tap("امتحان جديد", 30)
        p.see("أونلاين")
        p.settle()
        p.tap("أونلاين")
        p.settle()
        p.write(0, "Quiz 1")
        p.press(p.reach("التالي: الأسئلة"))
        p.tap("اكتب أول سؤال", 30)
        p.see("سؤال جديد")
        p.settle()
        p.write(0, "2 + 2 = ?")
        for box, text in ((1, "3"), (2, "4")):
            p.write(box, text)
        p.press(p.reach("إجابة صحيحة", nth=1))
        p.shot("question")
        p.press(p.reach("حفظ", exact=True))
        p.tap("حفظ الأسئلة (1)", 30)
        step("prepared with the internet, opened without it")
        p.press(p.reach("جهّز الامتحان", exact=True, kind="Button"))
        p.reach("افتح الدخول للطلاب", times=3, within=90)
        p.shot("exam-ready")
        p.press(p.reach("افتح الدخول للطلاب"))
        p.see("ابدأ الامتحان", 60)
        p.settle()
        p.shot("exam-open")

    def students(self, family):
        """A student in a browser, and one with the family app; they sit the exam while the teacher watches."""
        p = self.p
        subprocess.run(["adb", "forward", "tcp:18080", "tcp:8080"], check=True, stdout=subprocess.DEVNULL)
        browser = subprocess.Popen(
            ["node", os.path.join(HERE, "student.mjs"), "http://127.0.0.1:18080", self.card, self.args.shots],
            stdout=subprocess.PIPE,
            text=True,
        )
        step(f"a student without the app, with his card's code {self.card}")
        p.tap("موافقة", 90)
        p.see("الطلاب (1)", 60)
        p.shot("student-in")
        p.tap("ابدأ الامتحان")
        p.see("إيقاف مؤقت", 60)
        out, _ = browser.communicate(timeout=240)
        print("  " + out.strip().replace("\n", "\n  "))
        if browser.returncode != 0:
            raise Lost("the student's page did not go as it should")
        p.reach("سلّم", times=3, within=60)
        p.shot("handed-in")
        if family:
            family()
        step("the exam ends, and its results wait for the teacher")
        p.press(p.reach("إنهاء الامتحان"))
        p.tap("إنهاء", exact=True, kind="Button")
        p.see("الامتحان خلص", 60)
        p.shot("exam-over")
        p.tap("شوف النتايج")
        p.see("Omar Tarek", 90)
        p.shot("results")

    # ---- the family

    def parent(self):
        p = self.p
        step("a parent types the code")
        p.open(FAMILY)
        p.tap("إضافة كود", 120)
        p.see("تأكيد", 60)
        p.settle()
        p.write(0, self.codes["parent"].replace("-", ""))
        p.shot("family-code")
        p.press(p.reach("تأكيد"))
        if self.args.ask_consent:
            step("is asked for his consent, and gives it")
            p.see("موافقة ولي الأمر", 90)
            p.settle()
            p.shot("family-consent")
            p.reach("قريت النص")
            p.write(-1, "Tarek Adel")
            p.press(p.reach("قريت النص"))
            p.press(p.reach("موافق", exact=True, kind="Button"))
        p.see("Omar Tarek", 90)
        p.settle()
        p.shot("family-home")
        step("and is not asked for it a second time")
        p.close(FAMILY)
        p.open(FAMILY)
        p.see("Omar Tarek", 120)
        for asked in ("تأكيد", "إضافة كود", "موافقة ولي الأمر"):
            if p.look(asked):
                raise Lost(f"the app asks again: {asked}")
        p.shot("family-again")

    # ---- what only the phone's own records say

    def nothing_readable(self, package):
        """The database is encrypted: whoever copies it off a lost phone reads nothing."""
        p = self.p
        listing = p.shell(f"ls /data/data/{package}/databases 2>/dev/null", check=False).split()
        bases = [f for f in listing if f.endswith(".db")]
        if not bases:
            raise Lost(f"{package} keeps no database: {listing}")
        for f in bases:
            head = p.adb("exec-out", f"head -c 16 /data/data/{package}/databases/{f}", binary=True)
            if head.startswith(b"SQLite format 3"):
                raise Lost(f"{f} can be read by anybody who copies it")
        step(f"{package}: {len(bases)} database file(s), none readable")

    def nothing_stopped(self):
        log = self.p.adb("logcat", "-d", check=False)
        with open(os.path.join(self.args.shots, "logcat.txt"), "w") as f:
            f.write(log)
        bad = [
            line
            for line in log.splitlines()
            if ("FATAL EXCEPTION" in line or "ANR in online.mudarris" in line or re.search(r"\bE[/ ]flutter\b", line))
        ]
        # The system's own programs stop on a slow virtual phone too: only ours count.
        ours = [l for l in bad if "flutter" in l or "online.mudarris" in l] + [
            l for l in log.splitlines() if "Process: online.mudarris" in l
        ]
        if ours:
            raise Lost("an app stopped, or an error nobody caught:\n  " + "\n  ".join(ours[:20]))


def main():
    a = argparse.ArgumentParser()
    a.add_argument("--teacher", required=True)
    a.add_argument("--family", required=True)
    a.add_argument("--domain", required=True)
    a.add_argument("--ca", required=True)
    a.add_argument("--shots", required=True)
    a.add_argument("--patience", type=float, default=1.0)
    a.add_argument("--ask-consent", help="a command that turns the guardian's consent on, run before the parent opens the app")
    args = a.parse_args()
    p = Phone(args.shots, patience=args.patience)
    w = Walk(p, args)
    try:
        step(f"Android {p.shell('getprop ro.build.version.release')}")
        introduce(p, args.ca, args.domain)
        p.network(True)
        for package, apk in ((TEACHER, args.teacher), (FAMILY, args.family)):
            p.shell(f"pm uninstall {package}", check=False)
            p.install(apk)
        p.adb("logcat", "-c", check=False)
        w.sign_up()
        w.group()
        w.roll_call()
        w.payment_without_network()
        w.restart()
        w.codes_of_the_family()
        w.exam()
        w.students(None)
        if args.ask_consent:
            subprocess.run(args.ask_consent, shell=True, check=True)
        w.parent()
        w.nothing_readable(TEACHER)
        w.nothing_readable(FAMILY)
        w.nothing_stopped()
    except (Lost, subprocess.SubprocessError, RuntimeError) as e:
        print(f"\nFAILED: {e}", file=sys.stderr)
        try:
            w.nothing_stopped()
        except Lost as log:
            print(log, file=sys.stderr)
        return 1
    step("all of it worked")
    return 0


if __name__ == "__main__":
    sys.exit(main())

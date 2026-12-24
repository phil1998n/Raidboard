"""Nennt jeden Test aus JUnit-XML-Dateien mit seinem Ergebnis, bei Fehlern mit den ersten Zeilen des Stacktraces."""
import sys
import xml.etree.ElementTree as ElementTree

for path in sys.argv[1:]:
    for case in ElementTree.parse(path).iter("testcase"):
        failures = case.findall("failure") + case.findall("error")
        print("FEHLER" if failures else "übersprungen" if case.find("skipped") is not None else "ok", case.get("classname"), case.get("name"))
        for failure in failures:
            print("\n".join((failure.text or failure.get("message") or "").splitlines()[:40]))

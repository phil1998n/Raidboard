"""Compare the executed simulator suite with XCTest methods present in this checkout."""
import json
from pathlib import Path
import re
import subprocess
import sys


def expected(root):
    names = set()
    for folder in ["RaidboardTests", "RaidboardUITests"]:
        sources = list((root / folder).rglob("*.swift"))
        # Swift allows tests in extensions, including extensions in other files.
        suites = {name for source in sources for name in
                  re.findall(r"\bclass\s+(\w+)\s*:\s*XCTestCase\b", source.read_text())}
        for source in sources:
            suite = None
            for line in source.read_text().splitlines():
                cls = re.search(r"\bclass\s+(\w+)\s*:\s*XCTestCase\b", line)
                if cls:
                    suite = cls.group(1)
                extension = re.match(r"\s*extension\s+(\w+)\b", line)
                if extension:
                    suite = extension.group(1) if extension.group(1) in suites else None
                method = re.match(r"\s*(?:@MainActor\s+)?func\s+(test\w+)\(\)", line)
                if suite and method:
                    names.add(suite + "/" + method.group(1) + "()")
    return names


def check(required, nodes):
    observed = set()
    stack = list(nodes)
    while stack:
        node = stack.pop()
        stack.extend(node.get("children", []))
        if node.get("nodeType") != "Test Case":
            continue
        name = node["nodeIdentifier"]
        if node.get("result") != "Passed" or name in observed:
            raise ValueError("Non-passing or duplicate test: " + name)
        observed.add(name)
    if not required or observed != required:
        raise ValueError("Unexpected test inventory. Missing " + str(sorted(required - observed))
                         + ", extra " + str(sorted(observed - required)))
    return sorted(observed)


def verify(bundle):
    raw = subprocess.check_output(["xcrun", "xcresulttool", "get", "test-results", "tests",
                                   "--path", str(bundle)])
    required = expected(Path(__file__).resolve().parents[1])
    passed = check(required, json.loads(raw)["testNodes"])
    print("\n".join(passed))
    return passed


if __name__ == "__main__":
    verify(Path(sys.argv[1]))

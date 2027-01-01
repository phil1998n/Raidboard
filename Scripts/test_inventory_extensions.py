from pathlib import Path
from tempfile import TemporaryDirectory
import unittest

from inventory import expected


class ExtensionTests(unittest.TestCase):
    def test_inventory_includes_extensions_of_known_test_classes(self):
        with TemporaryDirectory() as folder:
            root = Path(folder)
            tests = root / "RaidboardTests"
            tests.mkdir()
            (tests / "A.swift").write_text("""
extension FlowTests {
    func testViaExtension() {}
}
extension Fixture {
    func testHelper() {}
}
""")
            (tests / "B.swift").write_text("""
final class FlowTests: XCTestCase {
    @MainActor func testBase() {}
}
""")
            self.assertEqual(expected(root), {"FlowTests/testBase()", "FlowTests/testViaExtension()"})

import unittest

from inventory import check


def case(name, result="Passed"):
    return {"nodeIdentifier": name, "nodeType": "Test Case", "result": result}


class ReportTests(unittest.TestCase):
    def test_missing_ui_case_fails_even_with_green_unit_result(self):
        with self.assertRaises(ValueError):
            check({"Unit/testA()", "UI/testB()"}, [case("Unit/testA()")])

    def test_skip_is_not_a_pass(self):
        with self.assertRaises(ValueError):
            check({"UI/testB()"}, [case("UI/testB()", "Skipped")])

    def test_duplicate_does_not_count_twice(self):
        with self.assertRaises(ValueError):
            check({"UI/testB()"}, [case("UI/testB()"), case("UI/testB()")])

    def test_nested_results(self):
        self.assertEqual(["UI/testB()"], check({"UI/testB()"}, [{"children": [case("UI/testB()")]}]))

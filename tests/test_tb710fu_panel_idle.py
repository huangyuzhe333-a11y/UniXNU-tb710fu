"""Exercise the current edge/gesture interface at the legacy 5 s idle timeout.
Standby cancellation and DP loan ownership are covered in test_tb710fu_standby_status.
"""
import unittest

if __package__:
    from . import test_tb710fu_panel_edges as edges
else:
    import test_tb710fu_panel_edges as edges


class PanelIdle(unittest.TestCase):
    def test_long_idle_panel_transitions(self):
        edges.PanelEdges().exercise_edges(5000)


if __name__ == "__main__":
    unittest.main()

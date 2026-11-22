"""Source-contract checks that supplement (NOT replace) Flutter widget/PDF tests."""
from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parents[1]
PDF = (ROOT/'lib/core/reports/report_pdf_service.dart').read_text()
SETTINGS = (ROOT/'lib/features/dashboard/presentation/app_settings_screen.dart').read_text()


class PdfAndSettingsSource(unittest.TestCase):
    def test_pdf_layout_uses_shared_adaptive_metadata_grid(self):
        self.assertIn('static pw.Widget _metadataGrid(', PDF)
        self.assertIn('return _metadataGrid(font, [', PDF)
        self.assertIn('field.$2.runes.length > 39', PDF)
        self.assertNotIn('width: 184,', PDF)
        self.assertNotIn('width: 63,', PDF)

    def test_report_summary_stays_spanning_table(self):
        block = PDF[PDF.index('static pw.Widget _summaryBlock('):
                    PDF.index('static pw.TableRow _tableRow(')]
        self.assertIn('return pw.Table(', block)
        self.assertNotIn('height: 150', block)
        self.assertIn('localizeSystemMovementDescription(movement.details)', PDF)

    def test_settings_dialogs_do_not_set_state_after_successful_pop(self):
        files = [
            'lib/features/dashboard/presentation/directory_entry_dialog.dart',
            'lib/features/dashboard/presentation/business_profile_dialog.dart',
            'lib/core/settings/measurement_units_screen.dart',
        ]
        for path in files:
            with self.subTest(path=path):
                source = (ROOT/path).read_text()
                self.assertNotIn('} finally {\n      if (mounted) setState(', source)
                self.assertIn('if (mounted)', source)
        self.assertIn('CurrencyCodesDialog(', SETTINGS)


if __name__ == '__main__':
    unittest.main()

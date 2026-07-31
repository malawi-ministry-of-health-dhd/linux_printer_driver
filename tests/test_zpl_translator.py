#!/usr/bin/env python3

import re
import unittest
from pathlib import Path

from zpl_to_tspl import Settings, translate_zpl


ROOT = Path(__file__).resolve().parent.parent


class ZplToTsplTests(unittest.TestCase):
    def test_repository_sample(self) -> None:
        source = (ROOT / "tests/OCOM_T4201_test_label.zpl").read_bytes()
        result = translate_zpl(source, Settings())

        self.assertEqual(result.pages, 1)
        self.assertEqual(result.warnings, [])
        self.assertNotIn(b"SIZE ", result.data)
        self.assertNotIn(b"GAP ", result.data)
        self.assertNotIn(b"BLINE ", result.data)
        self.assertIn(b"BOX 8,8,806,279,3\r\n", result.data)
        self.assertIn(
            b'BARCODE 238,30,"128",130,0,0,3,3,"JOHNDOE"\r\n',
            result.data,
        )
        self.assertIn(b'TEXT 278,205,"5",0,1,1,"JOHN DOE"\r\n', result.data)
        self.assertTrue(result.data.endswith(b"PRINT 1,1\r\n"))

    def test_code39_qr_hex_text_and_copies(self) -> None:
        source = (
            b"^XA"
            b"^FO10,10^BY2,3,80^B3N,N,80,Y,N^FDABC123^FS"
            b"^FO20,120^BQN,2,4^FDLA,HELLO^FS"
            b"^FO20,220^A0N,24,16^FH^FDJOHN_20DOE^FS"
            b"^PQ3^XZ"
        )
        result = translate_zpl(source)

        self.assertIn(b'BARCODE 10,10,"39",80,1,0,2,2,"ABC123"', result.data)
        self.assertIn(b'QRCODE 20,120,L,4,A,0,M2,S7,"HELLO"', result.data)
        self.assertIn(b'TEXT 20,220,"3",0,1,1,"JOHN DOE"', result.data)
        self.assertTrue(result.data.endswith(b"PRINT 1,3\r\n"))

    def test_uncompressed_graphic_field_inverts_bitmap_polarity(self) -> None:
        source = b"^XA^FO1,2^GFA,2,2,1,80FF^XZ"
        result = translate_zpl(source)

        self.assertIn(b"BITMAP 1,2,1,2,0,\x7f\x00\r\n", result.data)

    def test_cups_media_bounds_and_square_font_for_patient_label(self) -> None:
        source = (
            b"^XA^PW750^LL450"
            b"^FO10,15^FB800,10,5,L,0"
            b"^A0N,30,30^FDJohn Banda - 1969-03-11 ^FS"
            b"^FO10,55^FB800,10,5,L,0"
            b"^A0N,30,30^FDP100100000025 (M)^FS"
            b"^FO10,90^FB800,10,5,L,0"
            b"^A0N,30,30^FDDedza, Chauma, Biwi James^FS"
            b"^FO20,130^BY4,150,8"
            b"^BCN,150,N,N,N^FDP100100000025^FS^FS^XZ"
        )
        result = translate_zpl(source, Settings())

        self.assertNotIn(b"SIZE ", result.data)
        self.assertNotIn(b"SIZE 93.8 mm,56.3 mm\r\n", result.data)
        self.assertIn(
            b'TEXT 10,15,"1",0,3,2,"John Banda - 1969-03-11"\r\n',
            result.data,
        )
        self.assertIn(
            b'BARCODE 20,130,"128",150,0,0,4,4,"P100100000025"\r\n',
            result.data,
        )
        self.assertTrue(any("^PW750" in warning for warning in result.warnings))
        self.assertTrue(any("^LL450" in warning for warning in result.warnings))

    def test_long_field_block_wraps_and_fits_configured_label(self) -> None:
        source = (
            b"^XA^PW750^LL450"
            b"^FO20,20^FB700,10,5,L,0^A0N,30,30"
            b"^FDVISIT: 26 Jul, 2026 (Getrude Milepa) | "
            b"VITALS: Ht 120cm, BP 120/70, Temp 37C, P 70, RR 20, "
            b"SpO2 80% | MAIN DIAGNOSIS: Urinary disease | "
            b"MEDICATIONS: Ciprofloxacin (500mg tablet) 1tab(s) BD "
            b"(Qty: 20), Ibuprofen (400mg tablet) 1tab(s) TDS "
            b"(Qty: 18)^FS^FS^XZ"
        )

        standard = translate_zpl(
            source,
            Settings(media_type="LabelGaps"),
        )
        smaller_settings = Settings.from_cups_options(
            "PageSize=Custom.80x30mm PaperType=LabelGaps"
        )
        smaller = translate_zpl(source, smaller_settings)

        standard_lines = re.findall(
            rb'^TEXT \d+,(\d+),"[^"]+",0,\d+,\d+,"([^"]*)"\r?$',
            standard.data,
            re.MULTILINE,
        )
        smaller_lines = re.findall(
            rb'^TEXT \d+,(\d+),"[^"]+",0,\d+,\d+,"([^"]*)"\r?$',
            smaller.data,
            re.MULTILINE,
        )

        self.assertGreater(len(standard_lines), 1)
        self.assertGreater(len(smaller_lines), 1)
        self.assertNotEqual(len(standard_lines), len(smaller_lines))
        self.assertIn(b"SIZE 102.0 mm,36.0 mm\r\n", standard.data)
        self.assertIn(b"SIZE 80.0 mm,30.0 mm\r\n", smaller.data)
        self.assertLess(max(int(y) for y, _line in standard_lines), 288)
        self.assertLess(max(int(y) for y, _line in smaller_lines), 240)

        for result, lines in ((standard, standard_lines), (smaller, smaller_lines)):
            rendered_text = b" ".join(line for _y, line in lines)
            self.assertIn(b"VISIT: 26 Jul, 2026", rendered_text)
            self.assertIn(b"MEDICATIONS: Ciprofloxacin", rendered_text)
            self.assertIn(b"Ibuprofen (400mg tablet)", rendered_text)
            self.assertIn(b"TDS (Qty: 18)", rendered_text)
            self.assertFalse(
                any("truncated" in warning for warning in result.warnings)
            )

        self.assertFalse(
            any("font was reduced" in warning for warning in standard.warnings)
        )
        self.assertTrue(
            any("font was reduced" in warning for warning in smaller.warnings)
        )

    def test_no_oversize_font_mode_and_closest_compatibility(self) -> None:
        source = b"^XA^FO10,10^A0N,30,30^FDSTRICT SIZE^FS^XZ"

        strict = translate_zpl(source, Settings())
        closest = translate_zpl(
            source,
            Settings(font_mode="Closest"),
        )

        self.assertIn(
            b'TEXT 10,10,"1",0,3,2,"STRICT SIZE"\r\n',
            strict.data,
        )
        self.assertIn(
            b'TEXT 10,10,"4",0,1,1,"STRICT SIZE"\r\n',
            closest.data,
        )

        strict_settings = Settings.from_cups_options(
            "ZPLFontMode=NoOversize"
        )
        closest_settings = Settings.from_cups_options(
            "ZPLFontMode=Closest"
        )
        self.assertEqual(strict_settings.font_mode, "NoOversize")
        self.assertEqual(closest_settings.font_mode, "Closest")

        with self.assertRaisesRegex(ValueError, "font mode"):
            Settings.from_cups_options("ZPLFontMode=Invalid")

    def test_cups_options_control_setup(self) -> None:
        settings = Settings.from_cups_options(
            "PageSize=w288h108 MediaMethod=Transfer PaperType=LabelMark "
            "GapsHeight=2 PrintSpeed=4 Darkness=10",
            2,
        )
        result = translate_zpl(b"^XA^FO0,0^FDOK^FS^XZ", settings)

        self.assertIn(b"BLINE 2.0 mm,0.0 mm\r\n", result.data)
        self.assertIn(b"SPEED 4\r\n", result.data)
        self.assertIn(b"DENSITY 10\r\n", result.data)
        self.assertIn(b"SET RIBBON ON\r\n", result.data)
        self.assertTrue(result.data.endswith(b"PRINT 1,2\r\n"))

    def test_calibrated_mode_preserves_printer_media_geometry(self) -> None:
        settings = Settings.from_cups_options(
            "PageSize=OCOM102x36 PaperType=Calibrated GapsHeight=3"
        )
        result = translate_zpl(b"^XA^FO0,0^FDOK^FS^XZ", settings)

        self.assertNotIn(b"SIZE ", result.data)
        self.assertNotIn(b"GAP ", result.data)
        self.assertNotIn(b"BLINE ", result.data)
        self.assertIn(b"SPEED 5\r\n", result.data)
        self.assertTrue(result.data.endswith(b"PRINT 1,1\r\n"))

    def test_explicit_gap_and_continuous_modes_emit_geometry(self) -> None:
        source = b"^XA^FO0,0^FDOK^FS^XZ"
        gaps = translate_zpl(
            source,
            Settings.from_cups_options(
                "PageSize=OCOM102x36 PaperType=LabelGaps GapsHeight=3"
            ),
        )
        continuous = translate_zpl(
            source,
            Settings.from_cups_options(
                "PageSize=OCOM102x36 PaperType=Continue"
            ),
        )

        self.assertIn(b"SIZE 102.0 mm,36.0 mm\r\n", gaps.data)
        self.assertIn(b"GAP 3.0 mm,0.0 mm\r\n", gaps.data)
        self.assertIn(b"SIZE 102.0 mm,36.0 mm\r\n", continuous.data)
        self.assertIn(b"GAP 0.0 mm,0.0 mm\r\n", continuous.data)
        self.assertNotIn(b"BLINE ", continuous.data)

    def test_custom_cups_media_size_in_millimetres(self) -> None:
        settings = Settings.from_cups_options(
            "media=Custom.80x30mm,Manual PaperType=LabelGaps GapsHeight=2"
        )
        result = translate_zpl(
            b"^XA^PW639^LL240^FO0,0^FDOK^FS^XZ",
            settings,
        )

        self.assertEqual(settings.width_dots, 639)
        self.assertEqual(settings.height_dots, 240)
        self.assertIn(b"SIZE 80.0 mm,30.0 mm\r\n", result.data)
        self.assertFalse(any("^PW" in warning for warning in result.warnings))
        self.assertFalse(any("^LL" in warning for warning in result.warnings))

    def test_custom_cups_media_size_in_points_and_bounds(self) -> None:
        settings = Settings.from_cups_options(
            "PageSize=Custom.226.77x85.04"
        )

        self.assertAlmostEqual(settings.width_mm, 80.0, places=2)
        self.assertAlmostEqual(settings.height_mm, 30.0, places=2)

        with self.assertRaisesRegex(ValueError, "outside"):
            Settings.from_cups_options("PageSize=Custom.120x30mm")

        with self.assertRaisesRegex(ValueError, "unsupported"):
            Settings.from_cups_options("PageSize=not-a-label-size")

    def test_unsupported_objects_warn_and_invalid_input_fails(self) -> None:
        result = translate_zpl(b'^XA^XGLOGO.GRF,1,1^XZ')
        self.assertTrue(any("^XG" in warning for warning in result.warnings))

        with self.assertRaisesRegex(ValueError, "no \\^XA"):
            translate_zpl(b"not a label")


if __name__ == "__main__":
    unittest.main()

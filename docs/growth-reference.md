# Growth charts / 生长曲线

The app plots records for the selected baby only. Growth data stay on device unless another separately configured app feature syncs them. The reference overlay is descriptive, not a diagnosis. It does not estimate the child's percentile, classify results, apply corrected age for prematurity, or translate home measurements between lying and standing positions. An unidentified sex hides the overlay and leaves measured points visible.

- **China** — National Health Commission, [WS/T 423—2022《7 岁以下儿童生长标准》](https://www.nhc.gov.cn/wjw/c100179/202211/5522cdcd113a4c3a89e0acf318818460/files/1733125082501_81468.pdf), tables A.1–A.4 for weight and length/height and A.11–A.12 for head circumference. Chart points stop at the last published table ages (81 months and 36 months respectively). Calendar months derive from the baby's civil birthday.
- **WHO** — [WHO Child Growth Standards](https://www.who.int/tools/child-growth-standards/standards), using the official [WHO Anthro anthropometric coefficients at b776d8a](https://github.com/WorldHealthOrganization/anthro/tree/b776d8a12b1c97369c748b561159fd2ec4f4db58/data-raw/growthstandards). The source package is copyright World Health Organization and distributed under GPL-3.0. The chart converts age in days to months using 30.4375 days per month and draws no lines after the last day in the official Anthro package. Reference values were cross-checked against the three pairs of WHO expanded percentile spreadsheets at all 1,960 sampled combinations (maximum difference 0.001 cm or kg). No endorsement by WHO is implied.

Both overlays use P3, P25, P50, P75, and P97. Lines connect sampled values without curve smoothing. Recumbent length and standing height are drawn as separate curves at the two-year transition. Data beyond a standard's covered ages remain visible as child measurements only.

To regenerate at the pinned version:

```sh
pdftotext -layout china.pdf china.txt
git -C path/to/anthro checkout b776d8a12b1c97369c748b561159fd2ec4f4db58
python3 scripts/generate-growth-reference.py china.txt path/to/anthro \
  Packages/BabyLogKit/Sources/BabyLogKit/GrowthReferenceTables.swift
```

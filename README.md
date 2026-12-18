# QuickLend security review (sample)

A security review of [QuickLend](https://github.com/arifintahu/quicklend), an open-source, over-collateralized lending
protocol, with a Foundry proof-of-concept test for every Medium-or-higher finding and a test showing each recommended
fix works. It is the sample deliverable for my Upwork offer *Solidity smart contract security review with Foundry tests*.

**Read the report:** [report/REPORT.pdf](report/REPORT.pdf) (or [REPORT.md](REPORT.md))

| | |
|---|---|
| Reviewed code | `arifintahu/quicklend` at commit `4aeecbf9ff68b558da745e7b823c3a48bf55f0e2`, pinned as the submodule `lib/quicklend` |
| Result | 0 Critical · 0 High · 2 Medium · 2 Low · 6 Informational |
| Scope, roles, value flows | [SCOPE.md](SCOPE.md) |
| Working papers (liquidation, pause, admin-lever and spec-vs-code tables, Slither triage, dismissal log) | [analysis/REVIEW-NOTES.md](analysis/REVIEW-NOTES.md) |

## Run the tests

Requires [Foundry](https://book.getfoundry.sh/getting-started/installation).

```bash
git clone --depth 1 --recurse-submodules --shallow-submodules \
  https://github.com/ArifinLabs/quicklend-security-review.git
cd quicklend-security-review
# already cloned without submodules?  git submodule update --init --recursive --depth 1
forge build
forge test
```

The shallow clone is about 40 MB and takes a couple of minutes; a full-history clone of the nested libraries takes
far longer. Expected: `16 tests passed, 0 failed`. Run one finding's tests with `forge test --match-path "test/poc/M01*"`.

## Layout

```
lib/quicklend/        QuickLend at the reviewed commit (submodule, unmodified)
test/poc/             PoCs for M-01 and M-02; each passes while the bug is present
test/fixes/           the same scenarios against the patched pool; each passes because the fix works
test/low/             tests backing the Low and Informational findings
test/utils/           shared fixture (markets configured like the project's testnet deployment)
src/fixes/            copies of LendingPool.sol with only the recommended fix applied
analysis/             review working notes and Slither triage
scripts/build_pdf.py  renders REPORT.md to report/REPORT.pdf (uv + headless Chrome/Edge)
```

Rebuild the PDF: `uv run --no-project --with markdown python scripts/build_pdf.py`

## Disclaimer

A security review reduces risk but does not guarantee the absence of vulnerabilities. See the report's
*Out of scope and limitations* section.

## License

MIT, see [LICENSE](LICENSE). QuickLend itself is under its own license in `lib/quicklend`.

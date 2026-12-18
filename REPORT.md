# QuickLend Smart Contract Security Review

**Reviewer:** Miftahul Arifin · **Date:** 2026-12-18 · **Commit:** [`4aeecbf9ff68b558da745e7b823c3a48bf55f0e2`](https://github.com/arifintahu/quicklend/tree/4aeecbf9ff68b558da745e7b823c3a48bf55f0e2) (`arifintahu/quicklend`, `main`)

---

## 1. Summary

QuickLend is an over-collateralized lending pool. Suppliers receive qToken shares whose value grows with interest,
borrowers carry debt shares against a borrow index, and liquidators repay unhealthy debt for discounted collateral.
Prices come from Chainlink.

| | |
|---|---|
| **Scope** | `LendingPool`, `qToken`, `ChainlinkPriceOracle`, `InterestRateModel`, `UiPoolDataProvider` and interfaces: 1,343 lines, 860 nSLOC (see [SCOPE.md](SCOPE.md)) |
| **Commit** | `4aeecbf9ff68b558da745e7b823c3a48bf55f0e2`, pinned as the git submodule `lib/quicklend` |
| **Review dates** | 2026-12-18 |
| **Method** | Manual line-by-line review with liquidation, pause, admin-lever and spec-vs-code tables; Slither (triaged); an independent fresh-eyes pass (it reproduced M-01 on its own); Foundry PoCs and fix tests for every Medium+; dependency and compiler-bug check |
| **Tests** | 16 Foundry tests in this repository (PoCs with control cases, fix checks, Low/Info checks); the project's own 113 tests also pass at this commit |

### Findings by severity

| Critical | High | Medium | Low | Informational |
|:-:|:-:|:-:|:-:|:-:|
| 0 | 0 | 2 | 2 | 6 |

### Overall assessment

The code is in good shape for its stage. It has been through earlier internal reviews (the repository's
`SECURITY_AUDIT.md`), and the standard lending-protocol pitfalls are handled correctly: donation-proof share accounting
with a virtual share, rounding in the protocol's favor, fee-on-transfer-safe inflows, Chainlink staleness and sequencer
checks, a 48-hour oracle timelock, a reentrancy lock that covers qToken hooks, and a bad-debt write-off. This review
found no Critical or High issues.

The two Medium findings sit where two safety features meet:

- **M-01:** the pause rule "borrowers cannot withdraw while paused" can be bypassed by moving collateral shares with a
  plain qToken transfer. This is exactly the oracle incident the pause exists for.
- **M-02:** the bad-debt write-off is skipped while any dust collateral remains, and that dust is either impossible
  (below 1 wei of the debt asset) or unprofitable to liquidate. The bad debt then accrues interest forever, credited
  to suppliers as if it were real.

Both have a short, tested fix. Before mainnet we recommend fixing both Mediums, deciding on L-01 and L-02, and keeping
the project's own mainnet blockers (timelock plus multisig owner, sequencer feed on L2s, a third-party audit).

---

## 2. Severity definitions

Severity = impact × likelihood. **Impact:** *high*, funds lost or permanently locked, or insolvency; *medium*, a
bounded or conditional loss, a defeated safety mechanism, or a temporary freeze; *low*, minor loss, griefing, or
accounting error without direct loss. **Likelihood:** *high*, anyone at any time; *medium*, a specific but realistic
state; *low*, an unusual state, an external failure, or a trusted role.

| Likelihood ↓ / Impact → | High | Medium | Low |
|---|---|---|---|
| **High** | Critical | High | Medium |
| **Medium** | High | Medium | Low |
| **Low** | Medium | Low | Low |

**Informational:** a spec mismatch, code-quality issue or design note with no exploitable impact. Issues that need a
malicious trusted owner are reported as centralization notes.

---

## 3. Findings

| ID | Title | Severity | Status |
|---|---|---|---|
| [M-01](#m-01) | qToken transfers bypass the pause rule that stops borrowers from withdrawing collateral | Medium | Open, fix tested |
| [M-02](#m-02) | Dust collateral blocks the bad-debt write-off; the unrecoverable debt accrues interest forever | Medium | Open, fix tested |
| [L-01](#l-01) | No collateral top-up during a pause; liquidation in the first block after `unpause` | Low | Open |
| [L-02](#l-02) | Suppliers can front-run the bad-debt write-off and leave the loss to the others | Low | Open |
| [I-01](#i-01) | Reserves are not set aside from cash and can be borrowed | Info | Open |
| [I-02](#i-02) | Interest accrual rounds in the borrower's favor, and compounding depends on activity | Info | Open |
| [I-03](#i-03) | Owner powers: an indefinite pause and arbitrary interest-rate model contracts | Info | Open |
| [I-04](#i-04) | `initMarket` allows `ltv == liqThreshold` | Info | Open |
| [I-05](#i-05) | `msg.sender != user` does not prevent self-liquidation | Info | Open |
| [I-06](#i-06) | The bad-debt write-off ignores deposits whose collateral flag is off | Info | Open |

All locations are `lib/quicklend/packages/contracts/src/<file>:<line>` at commit `4aeecbf`. PoC tests run with
`forge test --match-test <name>`.

---

<a id="m-01"></a>
### M-01: qToken transfers bypass the pause rule that stops borrowers from withdrawing collateral

**Severity:** Medium (impact high, likelihood low: needs an oracle incident severe enough to pause for, which is the case the pause is designed for)  
**Location:** `core/LendingPool.sol:613-623` (`checkHealthAfterTransfer`), `tokens/qToken.sol:79-86` (`_update`); compare `core/LendingPool.sol:195-197` (`withdraw`)  
**PoC:** `test/poc/M01_PauseBypassViaQTokenTransfer.t.sol` → `test_M01_borrowerExtractsCollateralDuringPauseViaTransfer`  
**Fix check:** `test/fixes/M01_PauseBypassFix.t.sol` (3 tests)

**Description.** `withdraw` deliberately refuses accounts with debt while the pool is paused:

```solidity
// During a pause only accounts without debt may withdraw: their exit needs no price, so a
// mispriced feed (often the reason for pausing) cannot be used to pull out collateral.
if (paused() && _hasDebt(msg.sender)) revert EnforcedPause();
```

qToken transfers are not pausable. A transfer only calls `checkHealthAfterTransfer(from)`, which prices the sender's
health with the **current oracle**, possibly the reason for the pause, and never reads `paused()`. A borrower transfers
collateral shares to a second, debt-free address, which then withdraws them (debt-free accounts may exit while paused).
Disabling collateral first (`setUserUseReserveAsCollateral`, also not paused) skips the health check entirely.

**Impact.** If a feed over-reports collateral and the owner pauses, borrowers can still extract all collateral the
wrong price calls surplus; once the feed is fixed the shortfall is bad debt for suppliers. In the PoC, a borrower with
10 WETH and 10,000 USDC of debt sees WETH reported at 2x during a pause, moves 6.5 WETH out through a second address,
and leaves 3.5 WETH ($7,000) against $10,000 of debt: about $3,000 of bad debt created while the pool was "frozen".

**Recommendation.** Apply the `withdraw` rule to share transfers, before the collateral-enabled early return:

```diff
 function checkHealthAfterTransfer(address user) external {
     if (!isRegisteredQToken[msg.sender]) revert CallerNotQToken();
     // Pool-driven share movements never call back; a callback while locked is a token-hook reentry.
     if (_reentrancyGuardEntered()) revert ReentrancyGuardReentrantCall();
+    // Same rule as withdraw(): while paused, an account with debt cannot move supply out.
+    if (paused() && _hasDebt(user)) revert EnforcedPause();

     address asset = qToken(msg.sender).UNDERLYING_ASSET();
     if (!userCollateralEnabled[asset][user]) return;
```

Fix tests: a borrower's transfer reverts while paused; debt-free holders still transfer; borrowers can after `unpause`.

---

<a id="m-02"></a>
### M-02: Dust collateral blocks the bad-debt write-off; the unrecoverable debt accrues interest forever

**Severity:** Medium (impact medium: unbacked supplier claims that keep growing, with the loss falling on the last suppliers to exit; likelihood medium: reached naturally by small leftover collateral, or on purpose with 1 wei)  
**Location:** `core/LendingPool.sol:332-337` (`_writeOffBadDebt` early return), `core/LendingPool.sol:313-314` (`liquidate`: `AmountTooSmall`), `core/LendingPool.sol:379-384` (`_computeSeize` capping)  
**PoC:** `test/poc/M02_DustCollateralBlocksBadDebtWriteOff.t.sol` → `test_M02_badDebtIsNotWrittenOff`, `test_M02_dustCollateralCannotBeLiquidated`, `test_M02_phantomInterestKeepsGrowingTheShortfall`; control case `test_M02_control_largerDustIsLiquidatableButUnprofitable`  
**Fix check:** `test/fixes/M02_BadDebtWriteOffFix.t.sol` (3 tests)

**Description.** Bad debt is written off only at the end of `liquidate`, and only when the borrower has **no**
collateral-enabled qToken balance left in any market:

```solidity
for (uint256 i = 0; i < len; i++) {
    address asset = marketList[i];
    if (userCollateralEnabled[asset][user] && markets[asset].qTokenAddress.balanceOf(user) > 0) return;
}
```

Any collateral left, even 1 wei in a second market (auto-enabled on first supply), skips the write-off, and
liquidating that dust does not help:

- `_computeSeize` caps the seize at the available shares and scales the covered debt down to `ceil(debt × 1 / seizeShares)`,
  which is 1 wei of the debt asset.
- `liquidate` then burns `1.divWad(borrowIndex)` = **0** debt shares as soon as the index is above 1.0, and reverts with
  `AmountTooSmall` (L314). This happens whenever the dust is worth less than 1 wei of the debt asset, for example
  1 wei of an 18-decimal token against USDC (6 decimals).
- There is no other path: `repay` has no `onBehalfOf`, and there is no admin write-off.

It also happens without intent: there is no minimum position, and leftover collateral whose bonus is below the gas
cost of a liquidation is never liquidated. The control test shows $0.50 of dust *can* be liquidated (the write-off then
runs) but pays the liquidator about $0.03.

**Impact.** The debt stays in `totalBorrowShares` and keeps accruing interest, credited to `totalSupplied` and
withdrawable `totalReserves`, and it inflates utilization and rates. Supplier claims outgrow their backing and the last
suppliers to exit pay the gap: the "ghost debt" the write-off was built to remove (the project's H-01). In the PoC,
1 wei of DAI collateral leaves ~547 USDC of debt that cannot be liquidated, and the shortfall grows by more than 10 USDC
of fictitious interest in a year.

**Recommendation.** Make the write-off reachable when the remaining collateral is dust, for example with a
permissionless function (tested in `src/fixes/LendingPoolM02.sol`):

```diff
+    /// @notice Collateral (USD, WAD) below which a position with HF < 1 counts as bad debt.
+    uint256 public constant BAD_DEBT_DUST_USD = 1e18;
+    error CollateralNotDust();
+
+    function writeOffBadDebt(address user) external nonReentrant {
+        _accrueAllUserMarkets(user);
+        if (_calculateHealth(user, false) >= WAD) revert PositionHealthy();
+
+        uint256 collateralUsd;
+        for (uint256 i = 0; i < marketList.length; i++) {
+            address asset = marketList[i];
+            Market storage market = markets[asset];
+            uint256 shares = market.qTokenAddress.balanceOf(user);
+            if (shares == 0 || !userCollateralEnabled[asset][user]) continue;
+            uint256 assets = _toAssets(market, shares, false);
+            collateralUsd += _toWad(assets, _assetDecimals[asset]).mulWad(_getValidatedPrice(asset));
+            market.qTokenAddress.burn(user, shares); // the dust's value stays with the other suppliers
+        }
+        if (collateralUsd > BAD_DEBT_DUST_USD) revert CollateralNotDust(); // also undoes the burns
+        _writeOffBadDebt(user);
+    }
```

Tune `BAD_DEBT_DUST_USD` to the chain's liquidation gas cost (or make it a bounded owner parameter). Complementary:
in `liquidate`, seize everything when the remainder would be below a minimum value, and set a minimum borrow size. The
fix tests confirm that anyone can clear the PoC position, nothing accrues afterwards, supplier claims are fully backed
by cash, and the call reverts for healthy accounts and for accounts with real collateral.

---

<a id="l-01"></a>
### L-01: No collateral top-up during a pause; liquidation in the first block after `unpause`
  
**Location:** `core/LendingPool.sol:161` (`supply` is `whenNotPaused`), `core/LendingPool.sol:274-277` (`liquidate` is `whenNotPaused`), `core/LendingPool.sol:636-638` (`unpause`)  
**Test:** `test/low/LowFindings.t.sol` → `test_L01_noTopUpDuringPause_liquidatedAtUnpause`

A pause blocks `supply` and `liquidate`, but prices and interest keep moving. A borrower whose health falls during a
pause cannot add collateral, and the first transaction after `unpause` can liquidate them for the full bonus, with no
grace period. Meanwhile, positions that cross below 1 cannot be liquidated, so bad debt can build up for the whole
pause. Repay stays open, which limits the harm to borrowers who hold the debt asset (hence Low).
**Recommendation:** let `supply` run while paused for accounts with debt (adding collateral only lowers risk), and
add a liquidation grace period after `unpause` (Aave v3.1 uses a per-asset `liquidationGracePeriod`).

<a id="l-02"></a>
### L-02: Suppliers can front-run the bad-debt write-off and leave the loss to the others
  
**Location:** `core/LendingPool.sol:332-357` (`_writeOffBadDebt`), `core/LendingPool.sol:191` (`withdraw`)  
**Test:** `test/low/LowFindings.t.sol` → `test_L02_supplierFrontRunsBadDebtWriteOff`

The loss is charged to whoever is still supplying when the write-off executes. An underwater position is visible
on-chain before it is liquidated, so a supplier can withdraw first and push their share of the loss onto the others. In
the test, one of two equal suppliers exits right before the liquidation and the other absorbs the whole ~547 USDC.
Pooled lending designs that socialize losses share this property. It matters most for large bad-debt events.
**Recommendation:** document it, and keep a reserve buffer large enough to absorb typical write-offs (reserves are
charged first). Faster write-offs (M-02) and tighter risk parameters reduce the window.

<a id="i-01"></a>
### I-01: Reserves are not set aside from cash and can be borrowed
  
**Location:** `core/LendingPool.sol:244` (`borrow` transfers any cash), `core/LendingPool.sol:114-125` (`withdrawReserves`)  
**Test:** `test/low/LowFindings.t.sol` → `test_I01_reservesCanBeBorrowed`

`borrow` can lend out all cash, including the part owed to reserves, so `withdrawReserves` reverts until borrowers
repay, and utilization can exceed 100% of `totalSupplied` (the IR model caps it at 100%). This does not lose funds.
If reserves are meant to be a liquid backstop for M-02 and L-02, require `amount <= cash - totalReserves` in `borrow`.

<a id="i-02"></a>
### I-02: Interest accrual rounds in the borrower's favor, and compounding depends on activity
  
**Location:** `core/LendingPool.sol:413-415`

The NatSpec says rounding always favors the protocol, but `borrowRate * timeDelta / SECONDS_PER_YEAR` and
`borrowIndex.mulWad(accumulatedFactor)` both round down, in the borrower's favor (at most 1 wei of index per accrual).
Interest is also simple within each accrual period, so the effective APR is lower in quiet markets than in busy ones.
Neither is material at current parameters. Round the index increment up (`mulWadUp`) to match the stated invariant,
and document the compounding behavior or use a Taylor-series approximation as Aave and Compound do.

<a id="i-03"></a>
### I-03: Owner powers: an indefinite pause and arbitrary interest-rate model contracts
  
**Location:** `core/LendingPool.sol:71-111` (`initMarket`), `core/LendingPool.sol:631-638` (`pause`/`unpause`)

Beyond the listing risk the project already documents (ADMIN-1), the owner can:

- pause indefinitely. Liquidations stop, interest accrues, and borrowers' exits are limited to repay.
- list a market with any contract as `_irModel`. A reverting model freezes accrual and therefore every action in that
  market, including `repay` and `withdraw`. A model returning an extreme rate inflates debt.

These need a trusted role, so they are not vulnerabilities. They support the project's own mainnet blocker of a
timelock plus multisig owner. Consider a maximum pause duration, or a guardian that can pause while only the timelock
can extend it.

<a id="i-04"></a>
### I-04: `initMarket` allows `ltv == liqThreshold`
  
**Location:** `core/LendingPool.sol:81`

`if (_ltv > _liqThreshold) revert InvalidLTV();` accepts equal values. A position borrowed to its maximum then becomes
liquidatable one second later, once any interest accrues. The deployed configs keep a 5-point buffer, so this is a
validation gap only. Use `>=`, or require a minimum buffer.

<a id="i-05"></a>
### I-05: `msg.sender != user` does not prevent self-liquidation
  
**Location:** `core/LendingPool.sol:281`

A borrower can liquidate themselves from a second address and keep the bonus. Because `liqThreshold × (1 + bonus) < 1`
is enforced, this always improves the position, so it is harmless. The check only adds gas and could give the
impression of a guarantee it does not provide. Remove it, or document it as best-effort.

<a id="i-06"></a>
### I-06: The bad-debt write-off ignores deposits whose collateral flag is off
  
**Location:** `core/LendingPool.sol:332-337`  
**Test:** `test/low/LowFindings.t.sol` → `test_I06_writeOffIgnoresNonCollateralDeposits`

`_writeOffBadDebt` treats a borrower as having "no collateral" when every collateral-enabled balance is zero, even if
they hold other deposits with the flag off. In the test, a borrower with 50,000 USDC deposited as non-collateral has
about 1,620 USDC of debt written off (socialized to suppliers) and then withdraws the full 50,000. Suppliers were never
exposed to that deposit (the borrower could not borrow against it, and Aave v3.3 behaves the same way), so this is
not a loss relative to the risk model. It does let a solvent account walk away from debt with a clean slate. Consider
applying non-collateral deposits of the same asset to the debt before socializing, or documenting the behavior.

---

## 4. Static analysis (Slither)

Slither 0.11 with 102 detectors, run on the project's contracts with libraries, mocks, tests and scripts filtered out:
80 results, all triaged. None is a vulnerability on its own.

| Detector | Count | Triage |
|---|---:|---|
| reentrancy-no-eth | 3 | False positive. The calls go to the pool's own qToken, `seize` suppresses the callback, every entry point is `nonReentrant`, and the callback rejects re-entry. |
| incorrect-equality | 7 | Zero-amount guards, not manipulable comparisons. The `liquidate` guard at L314 is the revert behind M-02. |
| unused-return | 4 | Unused `latestRoundData` fields (`roundId`, `answeredInRound` are deprecated) and UI tuple reads. Intended. |
| calls-loop | 36 | Loops bounded by `MAX_MARKETS = 20` over the pool's own contracts. The oracle-revert DoS is covered in [analysis/REVIEW-NOTES.md](analysis/REVIEW-NOTES.md). |
| timestamp | 12 | Intended uses (accrual, staleness, timelock). |
| missing-zero-check | 1 | False positive. `initMarket` already rejects `address(0)`. |
| naming, complexity, immutable-states | 17 | Style only. |

The full per-detector triage and the command line are in [analysis/REVIEW-NOTES.md](analysis/REVIEW-NOTES.md#6-slither-triage).

## 5. What was checked and found sound

Each item has a written trace in [analysis/REVIEW-NOTES.md](analysis/REVIEW-NOTES.md).

- **Oracle:** sign, zero, future and stale `updatedAt` per feed heartbeat, L2 sequencer down and grace period,
  write-once feeds, 48 h timelock on oracle replacement, and the new oracle must price every market. Debt-free users
  never touch the oracle, so feed outages cannot lock them in.
- **Share accounting:** the exchange rate uses internal `totalSupplied` with a +1 virtual share and asset, so donations
  and first-depositor inflation do not work.
- **Rounding:** supply shares down, withdraw shares up, debt shares up on borrow and down on repay, health
  (collateral down, debt up), seized shares down.
- **Liquidation:** close factor, full close below HF 0.95, `liqThreshold × (1 + bonus) < 1` enforced, seizure capped
  at the available collateral with debt scaled, fee-on-transfer debt scaled to the amount received, and the collateral
  must be enabled.
- **Reentrancy:** `nonReentrant` on every state-changing entry point, the qToken callback rejects re-entry, and checks
  come before interactions.
- **Access control:** `Ownable2Step`, `renounceOwnership` disabled, every admin function `onlyOwner`, reserve
  withdrawal capped.
- **Token quirks:** `SafeERC20` handles missing return values, inflows are measured with balance before and after,
  decimals are normalized up to and above 18, and feeds with more than 18 decimals are rejected. Rebasing tokens are
  not supported (a negative rebase breaks `cash + borrowed == supplied + reserves`), so they should not be listed.
- **DoS:** markets are capped at 20, so per-account loops are bounded.
- **Toolchain:** solc 0.8.39's two listed bugs do not apply (one needs ABI coder v1; the optimizer one is checked by a
  differential run). The project's 113 tests pass with the optimizer both on and off. OpenZeppelin 5.7.0 and Solady
  0.1.27 have no advisories affecting the code used.

**Already known to the project and still open at this commit** (from its `SECURITY_AUDIT.md`; not counted above):
ADMIN-1 (owner can list a self-priced market), L-05 (collateral auto-enable griefing with 1 wei of qToken), L-06 (no
min/max answer bounds; a broken feed needs the 48 h oracle swap).

## 6. Out of scope and limitations

- Only the files listed in [SCOPE.md](SCOPE.md), at commit `4aeecbf`, were reviewed. The mocks, deploy scripts
  (beyond reading their parameters), the web app, the API and indexer, and the libraries were not. Later commits
  are not covered.
- Deployment and operations were not reviewed: who holds the owner keys, the actual feed addresses and heartbeats per
  chain, and the timelock or multisig setup.
- Economic risk parameters (LTVs, rate curves, caps) were reviewed only for internal consistency, not calibrated
  against market data.
- This was a time-boxed review by one reviewer. **A security review reduces risk but cannot guarantee that the code is
  free of vulnerabilities.** It is not an endorsement of the project, nor investment advice. Fixes should be reviewed
  again once they are applied to the codebase.

## Appendix: reproducing the results

```bash
git clone --depth 1 --recurse-submodules --shallow-submodules \
  https://github.com/ArifinLabs/quicklend-security-review.git
cd quicklend-security-review
forge build
forge test                  # 16 tests: test/poc, test/fixes, test/low
```

The patched contracts used by the fix tests are full copies of `LendingPool.sol` with only the recommended change
applied: `src/fixes/LendingPoolM01.sol` and `src/fixes/LendingPoolM02.sol`.

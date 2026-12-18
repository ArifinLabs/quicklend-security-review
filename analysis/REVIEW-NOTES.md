# Review notes (working papers)

These are the working tables behind `REPORT.md`. Line numbers refer to
`lib/quicklend/packages/contracts/src/` at commit `4aeecbf`. "Attack" columns record the worst case tried for each row.

## 1. Liquidation and health paths

HF = Σ(collateral value × weight) / Σ(debt value). Collateral is rounded down and debt up (`_calculateHealth`, L547-582).

| Path | Weight used | Rounding | Checks | Value moved | Attack tried | Verdict |
|---|---|---|---|---|---|---|
| `borrow` L226 | LTV | debt shares rounded up (`divWadUp`) | not paused, listed, not frozen, borrow cap, HF ≥ 1 after the borrow | `amount` out | borrow 1 wei repeatedly; borrow reserves | Safe. Reserves can be borrowed (I-01). |
| `withdraw` L191 | LTV (only if the asset is collateral) | shares burned rounded up | listed; while paused only debt-free accounts; HF ≥ 1 after | `amount` out | withdraw during pause with debt | Blocked, but bypassed by qToken transfer (**M-01**). |
| qToken `transfer` → `checkHealthAfterTransfer` L613 | LTV | as `_calculateHealth` | registered qToken, not re-entered, HF ≥ 1 **only if collateral enabled** | shares move | transfer while paused; transfer after disabling collateral | **M-01**: no pause check. Disable-then-transfer needs HF ≥ 1 at the disable, so it is safe. |
| `setUserUseReserveAsCollateral(false)` L145 | LTV | — | HF ≥ 1 after | none | disable while paused, then transfer | Part of the M-01 path. |
| `repay` L249 | — | shares burned rounded down | debt > 0 | `received` in | 1-wei repay at index > 1 | Pays 1 wei for 0 shares. Favors the protocol. Safe. |
| `liquidate` L274 | liq. threshold | seize shares rounded down; covered debt rounded up when capped | not paused, both listed, caller ≠ user, collateral enabled, HF < 1, close factor | debt in, qToken shares to the liquidator | dust collateral; fee-on-transfer debt; HF just below 1; self-liquidation from a second address | **M-02** (dust cannot be seized, `AmountTooSmall` L314). Self-liquidation through another address is allowed (I-05). |
| `_writeOffBadDebt` L332 | — | debt rounded up | runs only at the end of `liquidate`, and only when no collateral-enabled balance is left | `totalSupplied` and `totalReserves` reduced | 1 wei of collateral elsewhere; withdraw just before the write-off | **M-02**; front-run exit (L-02). |
| Threshold edge | — | — | `initMarket` allows `ltv == liqThreshold` (L81) | — | a max borrow becomes liquidatable one second later | Deploy configs keep a 5-point buffer, so this is I-04. |

## 2. What each switch blocks

| Switch | supply | withdraw | borrow | repay | liquidate | qToken transfer | collateral toggle |
|---|---|---|---|---|---|---|---|
| `pause()` | blocked | debt-free accounts only | blocked | open | **blocked** | **open (M-01)** | open |
| `setBorrowFrozen` | open | open | blocked (that market) | open | open | open | open |
| supply/borrow cap | blocked above the cap | open | blocked above the cap | open | open | open | open |
| oracle reverts or price 0 | open | open if no debt | blocked | open | blocked for affected users | open if no debt | open if no debt |

While paused, borrowers cannot add collateral and nobody can liquidate, and there is no grace period after `unpause` (L-01).

## 3. Admin levers

| Lever | Bound | Worst accepted value | Effect on users | Note |
|---|---|---|---|---|
| `initMarket` | ltv ≤ lt < 1, bonus ≤ 20%, lt × (1 + bonus) < 1, ≤ 20 markets, oracle must price the asset | a self-priced asset, or an arbitrary `_irModel` contract | drain liquidity (known ADMIN-1); a reverting or huge-rate IR model freezes or inflates that market | Centralization (I-03) |
| `setMarketCaps` / `setBorrowFrozen` | none | cap 0 means unlimited; freeze | only blocks new positions | Safe |
| `withdrawReserves` | ≤ accrued reserves | all reserves | none for suppliers | Safe |
| `pause` | none, no time limit | paused indefinitely | liquidations stop and interest keeps accruing; M-01 and L-01 apply | I-03 |
| `proposeOracle` / `confirmOracle` | 48 h timelock; the new oracle must price every market | any oracle after 48 h | users get 48 h notice; proposing again resets the timer (acts as a cancel) | Safe |
| `ChainlinkPriceOracle.setFeed` | write-once, heartbeat 60 s to 7 d, decimals ≤ 18 | 7-day heartbeat | stale prices accepted for up to 7 days | Known (project item L-06) |

## 4. Spec vs code

| Source | Claim | Code | Match? |
|---|---|---|---|
| `LendingPool.withdraw` comment L195; CLAUDE.md | "During a pause only accounts without debt may withdraw … a mispriced feed cannot be used to pull out collateral" | qToken transfers are not paused | **No (M-01)** |
| CLAUDE.md | "Bad debt (debt with no collateral left after a liquidation) is written off" | only when the collateral-enabled balance is exactly 0 | **No (M-02)** |
| `LendingPool` NatSpec L23 | "Rounding always favors the protocol" | interest accrual rounds down: `mulWad(accumulatedFactor)` and `rate * dt / year` (L413-415) | Minor (I-02) |
| CLAUDE.md | "Pause blocks supply, borrow and liquidate; repay always works" | yes | Yes |
| CLAUDE.md | "Users without debt never touch the oracle" | `_calculateHealth` returns early (L551) | Yes |
| CLAUDE.md | "`totalSupplied` is internal accounting, never `balanceOf`" | yes; donations do not move the rate | Yes |
| TECH_SPEC | close factor 50%, 100% below HF 0.95; max bonus 20% | L33, L36, L37 | Yes |
| CLAUDE.md | "Caps and borrow freeze only block new supply/borrow, never exits" | yes | Yes |

## 5. Dependencies and toolchain

| Item | Version | Advisories that apply | Verdict |
|---|---|---|---|
| solc | 0.8.39 (via-IR, optimizer on) | `UnusedStoreEliminatorStaleOverlap` (low, Yul optimizer); `ABIDecodeStaticArrayMemoryAliasing` (needs ABI coder v1 and no via-IR, so it does not apply) | The upstream suite passes with the optimizer on and off (differential run) |
| OpenZeppelin | 5.7.0 | GHSA-9rcw-c2f9-2j55 (`Bytes.lastIndexOf`) is not used | None |
| Solady | 0.1.27 | ERC4337Factory advisory (< 0.1.24) is not used | None |

## 6. Slither triage

`slither lib/quicklend/packages/contracts --filter-paths "packages/contracts/lib/|src/mocks/|packages/contracts/test/|packages/contracts/script/"`
(Slither 0.11.x, 102 detectors): 80 results.

| Detector (count) | Example location | Triage |
|---|---|---|
| reentrancy-no-eth (3) | `liquidate` writes after `qToken.seize`; `withdraw` writes `totalSupplied` after `q.burn`; `qToken.seize` writes `_inPoolOperation` after `_transfer` | **False positive.** The calls go to the pool's own qToken. `seize` sets `_inPoolOperation`, so no callback happens. `burn` has no hook. Every entry point is `nonReentrant`, and `checkHealthAfterTransfer` reverts while the lock is held. |
| incorrect-equality (7) | `shares == 0`, `amount == 0`, `sharesBurnt == 0 \|\| seizeShares == 0` | Not manipulable equalities; these are zero-amount guards. **But** the `liquidate` guard at L314 is the revert that makes dust collateral impossible to seize (M-02), and `withdraw` L207 strands zero-value shares. Kept as context for M-02. |
| unused-return (4) | `latestRoundData` ignores `roundId`/`answeredInRound`; UI provider tuple reads | Intended. `answeredInRound` is deprecated by Chainlink, and staleness is checked through `updatedAt`. |
| calls-loop (36) | `_calculateHealth`, `_accrueAllUserMarkets`, `confirmOracle` | Bounded by `MAX_MARKETS = 20`, and the targets are the pool's own qTokens, IR models and oracle. The one DoS vector (an oracle revert) is covered in table 2. |
| timestamp (12) | accrual, staleness, timelock | Intended uses; a validator's drift of a few seconds is immaterial. |
| missing-zero-check (1) | `qToken` constructor `_underlyingAsset` | `initMarket` already rejects `address(0)`. False positive. |
| naming-convention (15), cyclomatic-complexity (1), immutable-states (1) | style | Informational; not reported. |

## 7. Dismissal log

`file:line | what looked wrong | why it is safe (trace to the money)`

- `LendingPool.sol:460-474` | first-depositor share inflation | the exchange rate uses internal `totalSupplied`, so a donation changes cash but not the rate. The attacker can raise `totalSupplied` without minting shares only through interest, which needs real borrowers paying it, and the +1 virtual share/asset caps the round-down at one share. No victim loss above 1 wei.
- `LendingPool.sol:416` | `borrowedAfter` rounded up adds 1 wei of "interest" per accrual | rounding up applies to the aggregate `totalBorrowShares × index`, so it adds ≤ 1 wei per accrual, not per user, and it is never larger than the sum of the users' rounded-up debts. Suppliers' claims stay ≤ what borrowers owe.
- `LendingPool.sol:353` | `totalSupplied` clamped to 0 when the loss exceeds it | `cash + borrowed = supplied + reserves` before the write-off, so after the clamp any stranded cash is ≤ reserves. Remaining shares are worth ~0, which matches the real loss. A deposit `x` then mints `x·(S+1)` shares, about `x/(x+1)` of the new supply, so the depositor's claim is ≈ `x` and old holders keep ≈ 1 wei.
- `LendingPool.sol:283` | liquidator seizes collateral the user disabled | `liquidate` requires `userCollateralEnabled`, and an unhealthy user cannot disable (HF check). Safe.
- `LendingPool.sol:336` | the write-off ignores deposits whose collateral flag is off | the borrower could never borrow against those deposits, so suppliers' exposure was only the enabled collateral. Same model as Aave v3.3. Reported as I-06 after the fresh-eyes pass flagged it.
- `LendingPool.sol:305-311` | fee-on-transfer debt in liquidation | covered debt and seize are scaled to `received`, so the liquidator gets collateral only for what arrived. Safe.
- `LendingPool.sol:616` | ERC-777 or hook token re-entering through a qToken transfer during a pool call | `checkHealthAfterTransfer` reverts while the guard is entered, and `seize` skips the callback. Safe.
- `ChainlinkPriceOracle.sol:181` | sequencer `startedAt` in the future would underflow | it reverts (checked arithmetic), which fails closed. Safe.
- `qToken.sol:79` | `from == to` transfer | the health check runs on `from`; no balance change. Safe.
- `LendingPool.sol:259-265` | repay more than the debt with a fee-on-transfer token | `toPull` is capped at the debt, and if `received < debt` only the received part is burned. Safe.

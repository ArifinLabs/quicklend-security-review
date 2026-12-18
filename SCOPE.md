# Scope: QuickLend smart contracts

| | |
|---|---|
| Repository | https://github.com/arifintahu/quicklend |
| Commit | `4aeecbf9ff68b558da745e7b823c3a48bf55f0e2` (`main`, 2026-12-13), pinned as the submodule `lib/quicklend` |
| Path | `packages/contracts/src` |
| Compiler | Solidity 0.8.39, `evm_version = cancun`, via-IR, optimizer 200 runs |
| Dependencies | OpenZeppelin Contracts 5.7.0, Solady 0.1.27 (`FixedPointMathLib`), Chainlink AggregatorV3 interface |
| Target chains | Ethereum, Base, BNB Chain (testnets only at this commit; no mainnet deployment) |

## Contracts in scope

nSLOC counts non-blank, non-comment lines.

| File | Lines | nSLOC | Role |
|---|---:|---:|---|
| `core/LendingPool.sol` | 639 | 448 | Every user entry point (supply, withdraw, borrow, repay, liquidate, collateral toggle). Holds all funds. Owner admin, pause, oracle timelock, bad-debt write-off. |
| `tokens/qToken.sol` | 87 | 44 | ERC-20 share token, one per market. Only the pool mints, burns and seizes. User transfers call back into the pool for a health check. |
| `oracles/ChainlinkPriceOracle.sol` | 96 | 56 | USD price per whole token in WAD, from Chainlink feeds. Checks sign, staleness (per-feed heartbeat) and optionally the L2 sequencer. Feeds are write-once. |
| `core/InterestRateModel.sol` | 82 | 51 | Kinked borrow-rate curve with immutable parameters and a reserve factor. |
| `periphery/UiPoolDataProvider.sol` | 112 | 83 | Read-only aggregation for the front end. Holds no funds. |
| `interfaces/*.sol` (6 files) | 327 | 178 | Interfaces, structs, events, errors. |
| **Total** | **1,343** | **860** | |

**Out of scope:** `src/mocks/` (test tokens and oracles, never deployed with real value), `script/` (read for deployment
parameters only), the off-chain apps (`apps/web`, `apps/api`), and the OpenZeppelin, Solady and forge-std libraries
(assumed correct at the pinned versions).

## Roles and trust assumptions

| Role | Holder | Powers | Trust |
|---|---|---|---|
| Pool owner | Deployer EOA at this commit (`Ownable2Step`; `renounceOwnership` disabled) | `initMarket` (list asset, IR model, LTV, threshold, bonus), `setMarketCaps`, `setBorrowFrozen`, `withdrawReserves` (capped at accrued reserves), `pause`/`unpause`, `proposeOracle` + `confirmOracle` (48 h timelock) | **Fully trusted.** The owner can list a self-priced market and drain liquidity (the project documents this as ADMIN-1 and requires a timelock and multisig before mainnet). Findings that need a malicious owner are reported as centralization notes, not vulnerabilities. |
| Oracle owner | Deployer EOA | `setFeed` once per asset (heartbeat 60 s to 7 days) | Trusted. It cannot replace an existing feed. |
| Chainlink feeds and L2 sequencer feed | External | Price and uptime data | Trusted to be honest, but **not** to be always live or always correct. Staleness, outages and wrong prices are in scope. |
| qToken | Deployed by the pool | Calls `checkHealthAfterTransfer` on user transfers | Trusted. The pool registers the qTokens it deploys. |
| Users, liquidators | Anyone | Supply, withdraw, borrow, repay, liquidate, transfer qTokens | Untrusted. They may act together, use several addresses, and front-run. |
| Listed assets | Chosen by the owner | ERC-20 | Assumed standard or fee-on-transfer. Rebasing, ERC-777 and blocklist tokens are discussed under token quirks. |

## External dependencies

- **Chainlink.** `latestRoundData()` on asset/USD feeds and, on L2s, the sequencer uptime feed. A price is rejected when
  it is `<= 0`, when `updatedAt` is 0 or in the future, or when it is older than the heartbeat. There are no min/max
  answer bounds. The testnet configs set no sequencer feed, and heartbeats are 26 h (USDC) and 2 h (WETH, WBTC).
- **OpenZeppelin 5.7.0:** `ERC20`, `SafeERC20`, `Ownable2Step`, `Pausable`, `ReentrancyGuard`.
- **Solady 0.1.27:** `FixedPointMathLib` (`mulWad`, `mulWadUp`, `divWad`, `divWadUp`, `mulDiv`, `mulDivUp`).

## How value moves

```
Supplier ──supply(asset, amt)──► LendingPool ──mint shares──► qToken (to supplier)
                                   │  totalSupplied += received   (internal ledger; balanceOf is never used)
Supplier ◄──withdraw──────────────┘  burn shares (rounded up), totalSupplied -= amt; health check if collateral

Borrower ──borrow(asset, amt)──► LendingPool: userBorrowShares += amt / borrowIndex (rounded up),
                                   health check with LTV, then transfer amt out
Borrower ──repay────────────────► shares burned = received / borrowIndex (rounded down)

Liquidator ──liquidate(coll, debt, user, x)──► needs HF(liqThreshold) < 1; close ≤ 50% (100% below HF 0.95)
            pays debt asset in  ◄── receives qToken(coll) shares worth debt × (1 + bonus)
            if the user has no collateral-enabled shares left: _writeOffBadDebt (reserves first, then suppliers)

Interest: borrowIndex grows by rate × Δt (simple interest per accrual). The new interest is split into
          totalSupplied (suppliers) and totalReserves (reserve factor). The owner withdraws reserves.
```

Accounting identity per asset (stated in the contract): `cash + totalBorrowed == totalSupplied + totalReserves`, up to
rounding. A supplier's claim is `shares × (totalSupplied + 1) / (qToken supply + 1)`. A borrower's debt is
`userBorrowShares × borrowIndex` (rounded up).

**Paths where value leaves the pool:** `withdraw` (health check when the asset is collateral; while paused, only
accounts without debt), `borrow` (LTV health check, caps, freeze), `withdrawReserves` (owner, up to reserves).
**Paths where value is reassigned without leaving:** `liquidate` (qToken seize), the bad-debt write-off (reduces
`totalSupplied`), and qToken `transfer` (LTV health check of the sender).

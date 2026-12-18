// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import { Test } from "forge-std/Test.sol";

import { LendingPool } from "quicklend/core/LendingPool.sol";
import { InterestRateModel } from "quicklend/core/InterestRateModel.sol";
import { MockPriceOracle } from "quicklend/mocks/MockPriceOracle.sol";
import { MockERC20 } from "quicklend/mocks/MockERC20.sol";
import { qToken } from "quicklend/tokens/qToken.sol";

/// @notice Shared setup: a pool with USDC (6 dp), WETH (18 dp) and DAI (18 dp) markets priced by an
///         owner-set mock oracle. `_deployPool` is virtual so fix tests can run the same scenario
///         against a patched pool from `src/fixes/` (same external interface).
abstract contract PoolFixture is Test {
    LendingPool internal pool;
    MockPriceOracle internal oracle;
    MockERC20 internal usdc;
    MockERC20 internal weth;
    MockERC20 internal dai;

    address internal owner = address(this);
    address internal alice = makeAddr("alice"); // USDC supplier
    address internal bob = makeAddr("bob"); // borrower
    address internal bobAlt = makeAddr("bobAlt"); // second address controlled by bob
    address internal dave = makeAddr("dave"); // liquidator / keeper

    function _deployPool(address oracle_) internal virtual returns (address) {
        return address(new LendingPool(oracle_));
    }

    function setUp() public virtual {
        // Same curve as the repo's tests: 2% base, +10% at full utilization, 10% reserve factor.
        InterestRateModel irm = new InterestRateModel(0.02e18, 0.1e18, 0, 1e18, 0.1e18);
        oracle = new MockPriceOracle();
        pool = LendingPool(_deployPool(address(oracle)));

        usdc = new MockERC20("USD Coin", "USDC", 6, 0);
        weth = new MockERC20("Wrapped Ether", "WETH", 18, 0);
        dai = new MockERC20("Dai", "DAI", 18, 0);
        oracle.setPrice(address(usdc), 1e18);
        oracle.setPrice(address(weth), 2000e18);
        oracle.setPrice(address(dai), 1e18);

        pool.initMarket(address(usdc), address(irm), 0.8e18, 0.85e18, 0.05e18, "qUSDC", "qUSDC");
        pool.initMarket(address(weth), address(irm), 0.75e18, 0.8e18, 0.05e18, "qWETH", "qWETH");
        pool.initMarket(address(dai), address(irm), 0.8e18, 0.85e18, 0.05e18, "qDAI", "qDAI");

        address[4] memory users = [alice, bob, bobAlt, dave];
        for (uint256 i = 0; i < users.length; i++) {
            usdc.mint(users[i], 1_000_000e6);
            weth.mint(users[i], 100e18);
            dai.mint(users[i], 1_000_000e18);
            vm.startPrank(users[i]);
            usdc.approve(address(pool), type(uint256).max);
            weth.approve(address(pool), type(uint256).max);
            dai.approve(address(pool), type(uint256).max);
            vm.stopPrank();
        }

        vm.prank(alice);
        pool.supply(address(usdc), 100_000e6);
    }

    function _q(address asset) internal view returns (qToken q) {
        (,,,,, q,,,,) = pool.markets(asset);
    }

    function _totalSupplied(address asset) internal view returns (uint256 s) {
        (s,,,) = pool.accruedMarketState(asset);
    }

    function _totalBorrowed(address asset) internal view returns (uint256 b) {
        (, b,,) = pool.accruedMarketState(asset);
    }
}

// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import { ILendingPool } from "quicklend/interfaces/ILendingPool.sol";

import { LendingPoolM02 } from "../../src/fixes/LendingPoolM02.sol";
import { PoolFixture } from "../utils/PoolFixture.sol";

/// @notice M-02 fix check: a permissionless `writeOffBadDebt` clears positions whose collateral is dust.
contract M02_BadDebtWriteOffFixTest is PoolFixture {
    function _deployPool(address oracle_) internal override returns (address) {
        return address(new LendingPoolM02(oracle_));
    }

    function setUp() public override {
        super.setUp();
        vm.startPrank(bob);
        pool.supply(address(weth), 1e18);
        pool.supply(address(dai), 1);
        pool.borrow(address(usdc), 1500e6);
        vm.stopPrank();

        oracle.setPrice(address(weth), 1000e18);
        vm.prank(dave);
        pool.liquidate(address(weth), address(usdc), bob, type(uint256).max);
    }

    function test_M02Fix_anyoneCanWriteOffDustPosition() public {
        uint256 aliceBefore = pool.balanceOfUnderlying(address(usdc), alice);

        vm.prank(dave);
        LendingPoolM02(address(pool)).writeOffBadDebt(bob);

        assertEq(pool.borrowBalance(address(usdc), bob), 0, "debt written off");
        assertEq(_q(address(dai)).balanceOf(bob), 0, "dust collateral burned");
        assertLt(pool.balanceOfUnderlying(address(usdc), alice), aliceBefore, "loss realized pro rata now");

        // No phantom interest afterwards: nothing is borrowed, so nothing accrues.
        vm.warp(block.timestamp + 365 days);
        assertEq(_totalBorrowed(address(usdc)), 0);
        (uint256 supplied,,, uint256 reserves) = pool.accruedMarketState(address(usdc));
        assertGe(usdc.balanceOf(address(pool)), supplied + reserves, "claims are fully backed by cash");
    }

    function test_M02Fix_revertsWhileRealCollateralRemains() public {
        address carol = makeAddr("carol");
        weth.mint(carol, 1e18);
        vm.startPrank(carol);
        weth.approve(address(pool), type(uint256).max);
        pool.supply(address(weth), 1e18);
        pool.borrow(address(usdc), 700e6);
        vm.stopPrank();
        oracle.setPrice(address(weth), 800e18); // HF = 800 * 0.8 / 700 < 1, but $800 of collateral

        vm.expectRevert(LendingPoolM02.CollateralNotDust.selector);
        LendingPoolM02(address(pool)).writeOffBadDebt(carol);
    }

    function test_M02Fix_revertsForHealthyAccount() public {
        vm.expectRevert(ILendingPool.PositionHealthy.selector);
        LendingPoolM02(address(pool)).writeOffBadDebt(alice);
    }
}

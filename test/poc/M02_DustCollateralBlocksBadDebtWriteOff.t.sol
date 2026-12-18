// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import { ILendingPool } from "quicklend/interfaces/ILendingPool.sol";

import { PoolFixture } from "../utils/PoolFixture.sol";

/// @notice M-02 PoC. `_writeOffBadDebt` only runs at the end of `liquidate`, and only when the borrower has
///         no collateral-enabled qToken balance left in any market. One wei of collateral in a second market
///         is enough to skip it. Liquidating that dust reverts (`AmountTooSmall`: the covered debt rounds
///         to zero debt shares), and there is no other way to write the debt off. The unrecoverable debt
///         stays in `totalBorrowed` and keeps accruing interest that is credited to suppliers.
///         These tests PASS while the bug is present.
contract M02_DustCollateralBlocksBadDebtWriteOffTest is PoolFixture {
    function setUp() public override {
        super.setUp();
        // Bob: 1 WETH ($2,000) collateral plus 1 wei of DAI (auto-enabled as collateral), borrows 1,500 USDC.
        vm.startPrank(bob);
        pool.supply(address(weth), 1e18);
        pool.supply(address(dai), 1);
        pool.borrow(address(usdc), 1500e6);
        vm.stopPrank();
        assertTrue(pool.userCollateralEnabled(address(dai), bob));

        // WETH halves. HF ~0.53 allows a full close; the liquidator takes all the WETH.
        oracle.setPrice(address(weth), 1000e18);
        vm.prank(dave);
        pool.liquidate(address(weth), address(usdc), bob, type(uint256).max);
    }

    function test_M02_badDebtIsNotWrittenOff() public view {
        assertEq(_q(address(weth)).balanceOf(bob), 0, "all WETH collateral seized");
        assertEq(_q(address(dai)).balanceOf(bob), 1, "1 wei of DAI collateral remains");
        assertGt(pool.borrowBalance(address(usdc), bob), 540e6, "~547 USDC of debt stays on the books");
    }

    function test_M02_dustCollateralCannotBeLiquidated() public {
        vm.warp(block.timestamp + 1 days); // any interest moves borrowIndex above 1e18

        vm.startPrank(dave);
        vm.expectRevert(ILendingPool.AmountTooSmall.selector);
        pool.liquidate(address(dai), address(usdc), bob, type(uint256).max);
        vm.expectRevert(ILendingPool.AmountTooSmall.selector);
        pool.liquidate(address(dai), address(usdc), bob, 1);
        vm.stopPrank();
    }

    /// Control: dust worth more than 1 wei of the debt asset CAN be liquidated, and the write-off then runs.
    ///          So the revert above comes from the rounding (covered debt rounds to 0 debt shares), and the
    ///          only thing left for larger dust is economics: a liquidator spends gas to earn a few cents.
    function test_M02_control_largerDustIsLiquidatableButUnprofitable() public {
        address carol = makeAddr("carol");
        weth.mint(carol, 1e18);
        dai.mint(carol, 1e18);
        vm.startPrank(carol);
        weth.approve(address(pool), type(uint256).max);
        dai.approve(address(pool), type(uint256).max);
        pool.supply(address(weth), 1e18);
        pool.supply(address(dai), 0.5e18); // $0.50 of "dust"
        pool.borrow(address(usdc), 700e6);
        vm.stopPrank();
        oracle.setPrice(address(weth), 600e18); // carol: $600.50 collateral vs $700 debt
        vm.warp(block.timestamp + 1 days);

        vm.startPrank(dave);
        pool.liquidate(address(weth), address(usdc), carol, type(uint256).max);
        assertGt(pool.borrowBalance(address(usdc), carol), 0, "debt left, write-off skipped (dust)");
        uint256 before = usdc.balanceOf(dave);
        pool.liquidate(address(dai), address(usdc), carol, type(uint256).max); // succeeds
        vm.stopPrank();

        assertEq(pool.borrowBalance(address(usdc), carol), 0, "write-off ran once the dust was seized");
        assertLt(before - usdc.balanceOf(dave), 0.5e6, "liquidator paid < $0.50 to earn ~$0.03 of bonus");
    }

    function test_M02_phantomInterestKeepsGrowingTheShortfall() public {
        uint256 shortfallBefore = _shortfall();
        uint256 debtBefore = pool.borrowBalance(address(usdc), bob);
        assertGt(shortfallBefore, 540e6, "suppliers are owed ~547 USDC that does not exist");

        vm.warp(block.timestamp + 365 days);

        assertGt(pool.borrowBalance(address(usdc), bob), debtBefore + 10e6, "interest accrues on bad debt");
        assertGt(_shortfall(), shortfallBefore + 10e6, "and is credited to suppliers as if it were real");
    }

    /// @dev Supplier + reserve claims minus what the pool can actually recover (cash + debt other than Bob's).
    function _shortfall() internal view returns (uint256) {
        (uint256 supplied, uint256 borrowed,, uint256 reserves) = pool.accruedMarketState(address(usdc));
        uint256 recoverable = usdc.balanceOf(address(pool)) + borrowed - pool.borrowBalance(address(usdc), bob);
        return supplied + reserves - recoverable;
    }
}

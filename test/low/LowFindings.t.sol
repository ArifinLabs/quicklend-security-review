// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import { Pausable } from "@openzeppelin/contracts/utils/Pausable.sol";

import { PoolFixture } from "../utils/PoolFixture.sol";

/// @notice Tests backing the Low and Informational findings. Each PASSES while the behavior is present.
contract LowFindingsTest is PoolFixture {
    /// L-01: during a pause a borrower cannot add collateral (supply is paused) and nobody can liquidate,
    ///       but prices and interest keep moving. At unpause the position is liquidatable in the same block.
    function test_L01_noTopUpDuringPause_liquidatedAtUnpause() public {
        vm.startPrank(bob);
        pool.supply(address(weth), 1e18);
        pool.borrow(address(usdc), 1400e6);
        vm.stopPrank();

        pool.pause();
        oracle.setPrice(address(weth), 1600e18); // HF = 1600 * 0.8 / 1400 = 0.91

        vm.prank(bob);
        vm.expectRevert(Pausable.EnforcedPause.selector);
        pool.supply(address(weth), 1e18); // the top-up that would have saved the position

        vm.prank(dave);
        vm.expectRevert(Pausable.EnforcedPause.selector);
        pool.liquidate(address(weth), address(usdc), bob, type(uint256).max);

        pool.unpause();
        vm.prank(dave); // same block as the unpause
        pool.liquidate(address(weth), address(usdc), bob, type(uint256).max);
        assertEq(pool.borrowBalance(address(usdc), bob), 0, "fully closed with a 5% bonus to the liquidator");
    }

    /// L-02: the bad-debt loss lands on whoever is still supplying when the write-off runs. A supplier that
    ///       sees the liquidation coming withdraws first and avoids its share entirely.
    function test_L02_supplierFrontRunsBadDebtWriteOff() public {
        address carol = makeAddr("carol");
        usdc.mint(carol, 100_000e6);
        vm.startPrank(carol);
        usdc.approve(address(pool), type(uint256).max);
        pool.supply(address(usdc), 100_000e6);
        vm.stopPrank();

        vm.startPrank(bob);
        pool.supply(address(weth), 1e18);
        pool.borrow(address(usdc), 1500e6);
        vm.stopPrank();
        oracle.setPrice(address(weth), 1000e18); // bad debt of ~547 USDC once WETH is seized

        vm.prank(carol); // front-run
        pool.withdraw(address(usdc), type(uint256).max);
        vm.prank(dave);
        pool.liquidate(address(weth), address(usdc), bob, type(uint256).max);

        assertGe(usdc.balanceOf(carol), 100_000e6, "carol exits whole");
        assertLt(pool.balanceOfUnderlying(address(usdc), alice), 100_000e6 - 540e6, "alice absorbs the full loss");
    }

    /// I-06: the write-off forgives debt while the borrower still holds deposits whose collateral flag is off.
    function test_I06_writeOffIgnoresNonCollateralDeposits() public {
        vm.startPrank(bob);
        pool.supply(address(weth), 10e18);
        pool.supply(address(usdc), 50_000e6);
        pool.setUserUseReserveAsCollateral(address(usdc), false); // 10 WETH x 2000 x 0.75 = 15,000 >= 14,000
        pool.borrow(address(usdc), 14_000e6);
        vm.stopPrank();
        oracle.setPrice(address(weth), 1300e18);

        vm.prank(dave);
        pool.liquidate(address(weth), address(usdc), bob, type(uint256).max);
        assertEq(pool.borrowBalance(address(usdc), bob), 0, "~1,620 USDC of debt written off");

        vm.prank(bob);
        pool.withdraw(address(usdc), type(uint256).max);
        assertGt(usdc.balanceOf(bob), 1_000_000e6 + 14_000e6 - 50_000e6 + 49_000e6, "bob keeps his 50k deposit");
    }

    /// I-01: reserves are not set aside from cash, so they can be lent out and withdrawReserves can revert.
    function test_I01_reservesCanBeBorrowed() public {
        vm.startPrank(bob);
        pool.supply(address(weth), 100e18);
        pool.borrow(address(usdc), 50_000e6);
        vm.stopPrank();
        vm.warp(block.timestamp + 365 days);

        uint256 cash = usdc.balanceOf(address(pool));
        vm.prank(bob);
        pool.borrow(address(usdc), cash); // borrows supplier cash and reserves alike
        (,,, uint256 reserves) = pool.accruedMarketState(address(usdc));
        assertGt(reserves, 0);
        assertEq(usdc.balanceOf(address(pool)), 0);

        vm.expectRevert(); // ERC20InsufficientBalance from the token
        pool.withdrawReserves(address(usdc), reserves, owner);
    }
}

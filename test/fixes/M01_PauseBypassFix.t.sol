// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import { Pausable } from "@openzeppelin/contracts/utils/Pausable.sol";

import { LendingPoolM01 } from "../../src/fixes/LendingPoolM01.sol";
import { qToken } from "quicklend/tokens/qToken.sol";

import { PoolFixture } from "../utils/PoolFixture.sol";

/// @notice M-01 fix check: the same scenario against LendingPool with the recommended patch.
contract M01_PauseBypassFixTest is PoolFixture {
    function _deployPool(address oracle_) internal override returns (address) {
        return address(new LendingPoolM01(oracle_));
    }

    function setUp() public override {
        super.setUp();
        vm.startPrank(bob);
        pool.supply(address(weth), 10e18);
        pool.borrow(address(usdc), 10_000e6);
        vm.stopPrank();
        vm.prank(dave);
        pool.supply(address(weth), 1e18); // debt-free holder of qWETH

        oracle.setPrice(address(weth), 4000e18);
        pool.pause();
    }

    function test_M01Fix_borrowerCannotTransferCollateralDuringPause() public {
        qToken qWeth = _q(address(weth));
        vm.prank(bob);
        vm.expectRevert(Pausable.EnforcedPause.selector);
        qWeth.transfer(bobAlt, 6.5e18);
    }

    function test_M01Fix_debtFreeAccountCanStillTransferDuringPause() public {
        qToken qWeth = _q(address(weth));
        vm.prank(dave);
        qWeth.transfer(bobAlt, 0.5e18);
        assertEq(_q(address(weth)).balanceOf(bobAlt), 0.5e18);
    }

    function test_M01Fix_borrowerCanTransferAgainAfterUnpause() public {
        oracle.setPrice(address(weth), 2000e18);
        pool.unpause();
        qToken qWeth = _q(address(weth));
        vm.prank(bob);
        qWeth.transfer(bobAlt, 1e18); // 9 WETH x 2000 x 0.75 = 13,500 >= 10,000
        assertEq(_q(address(weth)).balanceOf(bobAlt), 1e18);
    }
}

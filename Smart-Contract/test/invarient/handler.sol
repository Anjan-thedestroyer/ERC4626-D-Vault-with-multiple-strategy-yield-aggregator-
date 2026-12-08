
// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {Test} from "forge-std/Test.sol";

import {Vault, IStrategy} from "../../src/Vault.sol";
import {Strategy} from "../../src/Strategy.sol";
import {Token} from "../../src/Token.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
contract VaultInvariantHandler is Test {
    Vault public vault;
    Token public token;

    address[] public actors;

    constructor(
        Vault _vault,
        Token _token
    ) {
        vault = _vault;
        token = _token;

        actors.push(address(0xA1));
        actors.push(address(0xA2));
        actors.push(address(0xA3));
        actors.push(address(0xA4));
    }

    function deposit(uint256 actorSeed, uint256 amount) external {
        address user = actors[actorSeed % actors.length];

        amount = bound(amount, 1, 1000 ether);

        deal(
            address(token),
            user,
            token.balanceOf(user) + amount
        );

        vm.startPrank(user);

        token.approve(address(vault), type(uint256).max);
        vault.deposit(amount, user);

        vm.stopPrank();
    }

    function withdraw(uint256 actorSeed, uint256 amount) external {
        address user = actors[actorSeed % actors.length];

        uint256 maxAssets = vault.maxWithdraw(user);

        if (maxAssets == 0) return;

        amount = bound(amount, 1, maxAssets);

        vm.prank(user);
        vault.withdraw(amount, user, user);
    }

    function redeem(uint256 actorSeed, uint256 shares) external {
        address user = actors[actorSeed % actors.length];

        uint256 userShares = vault.balanceOf(user);

        if (userShares == 0) return;

        shares = bound(shares, 1, userShares);

        vm.prank(user);
        vault.redeem(shares, user, user);
    }

    function invest() external {
        if (token.balanceOf(address(vault)) == 0) return;

        vm.prank(vault.owner());
        vault.invest();
    }

    function rebalance() external {
        vault.rebalance();
    }

    function simulateProfit(uint256 profit) external {
        uint256 strategyId = vault.activeStrategyId();

        address strategy = address(vault.strategies(strategyId));

        uint256 invested = IStrategy(strategy).totalAssets(address(vault));

        if (invested == 0) return;

        profit = bound(profit, 0, 100 ether);

        vm.prank(address(vault));
        Strategy(strategy).simulateProfit(profit);
    }

    function simulateLoss(uint256 loss) external {
        uint256 strategyId = vault.activeStrategyId();

        address strategy = address(vault.strategies(strategyId));

        uint256 invested = IStrategy(strategy).totalAssets(address(vault));

        if (invested == 0) return;

        loss = bound(loss, 0, invested);

        vm.prank(address(vault));
        Strategy(strategy).simulateLoss(loss);
    }

    function advanceTime(uint256 time) external {
        time = bound(time, 1, 30 days);

        vm.warp(block.timestamp + time);
    }
}

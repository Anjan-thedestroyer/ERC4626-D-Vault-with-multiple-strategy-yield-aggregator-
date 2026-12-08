
// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {Test} from "forge-std/Test.sol";
import {StdInvariant} from "forge-std/StdInvariant.sol";

import {Vault, IStrategy} from "../../src/Vault.sol";
import {Strategy} from "../../src/Strategy.sol";
import {Token} from "../../src/Token.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {VaultInvariantHandler} from "./handler.sol";

contract VaultInvariantTest is StdInvariant, Test {
    Vault public vault;
    Token public token;

    Strategy public strategy1;
    Strategy public strategy2;
    Strategy public strategy3;

    VaultInvariantHandler public handler;

    function setUp() public {
        token = new Token();

        vault = new Vault(
            IERC20(address(token)),
            "Vault share",
            "VSH",
            200
        );

        strategy1 = new Strategy(
            IERC20(address(token)),
            address(vault),
            5,
            1,
            9,
            1
        );

        strategy2 = new Strategy(
            IERC20(address(token)),
            address(vault),
            10,
            5,
            6,
            2
        );

        strategy3 = new Strategy(
            IERC20(address(token)),
            address(vault),
            20,
            10,
            3,
            5
        );

        IStrategy[3] memory strategies = [
            IStrategy(address(strategy1)),
            IStrategy(address(strategy2)),
            IStrategy(address(strategy3))
        ];

        vault.setStrategies(strategies);

        handler = new VaultInvariantHandler(vault, token);

        targetContract(address(handler));
    }

    // 1. Total share value must be backed by reported assets.
    function invariant_ShareValueNeverExceedsTotalAssets() public view {
        uint256 totalAssets = vault.totalAssets();

        uint256 shareValue = vault.convertToAssets(
            vault.totalSupply()
        );

        assertGe(totalAssets, shareValue);
    }

    // 2. Vault accounting must match idle assets plus strategy assets.
    function invariant_TotalAssetsAccountingIsCorrect() public view {
        uint256 expectedAssets = token.balanceOf(address(vault));

        for (uint256 i = 0; i < 3; i++) {
            expectedAssets += IStrategy(
                address(vault.strategies(i))
            ).totalAssets(address(vault));
        }

        assertEq(vault.totalAssets(), expectedAssets);
    }

    // 3. Individual user share value cannot exceed total vault assets.
    function invariant_UserSharesAreBacked() public view {
        address[4] memory users = [
            address(0xA1),
            address(0xA2),
            address(0xA3),
            address(0xA4)
        ];

        uint256 totalAssets = vault.totalAssets();

        for (uint256 i = 0; i < users.length; i++) {
            uint256 userValue = vault.convertToAssets(
                vault.balanceOf(users[i])
            );

            assertLe(userValue, totalAssets);
        }
    }

    // 4. Withdrawable assets cannot exceed total vault assets.
    function invariant_MaxWithdrawNeverExceedsTotalAssets() public view {
        address[4] memory users = [
            address(0xA1),
            address(0xA2),
            address(0xA3),
            address(0xA4)
        ];

        uint256 totalAssets = vault.totalAssets();

        for (uint256 i = 0; i < users.length; i++) {
            assertLe(
                vault.maxWithdraw(users[i]),
                totalAssets
            );
        }
    }

    // 5. Strategy assets must be included in totalAssets().
    function invariant_StrategyAssetsAreIncluded() public view {
        uint256 strategyAssets;

        for (uint256 i = 0; i < 3; i++) {
            strategyAssets += IStrategy(
                address(vault.strategies(i))
            ).totalAssets(address(vault));
        }

        assertLe(strategyAssets, vault.totalAssets());
    }
}

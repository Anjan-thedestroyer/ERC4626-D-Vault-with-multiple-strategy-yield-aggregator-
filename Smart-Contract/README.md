# ERC-4626 Yield Aggregator Vault

A Solidity-based, tokenized yield aggregator that autonomously evaluates, ranks, and allocates capital across multiple registered strategies. Built around the ERC-4626 tokenized vault standard, the protocol includes management fee accounting, permissionless strategy rebalancing, withdrawal prioritization, and protection against common vault vulnerabilities.

---

## Overview

Most yield aggregators either hard-code a single strategy or rely on off-chain keepers to decide where capital should be allocated.

This vault handles strategy selection on-chain. Whenever capital is deployed, the vault evaluates its registered strategies using performance, liquidity, risk, and cost metrics before directing funds to the highest-scoring strategy.

Rebalancing is permissionless, allowing anyone to update the strategy ranking without relying on a centralized operator.

The core idea is simple: provide a standardized interface for strategies, define a scoring mechanism that balances yield against risk and liquidity, and let the vault determine where capital should go.

## Architecture

```text
┌──────────────────────────────────────────────────┐
│                   Vault.sol                      │
│                                                  │
│  ERC-4626 · Ownable · ReentrancyGuard            │
│                                                  │
│  ┌────────────┐  ┌────────────┐  ┌────────────┐  │
│  │ Strategy A │  │ Strategy B │  │ Strategy C │  │
│  │ IStrategy  │  │ IStrategy  │  │ IStrategy  │  │
│  └────────────┘  └────────────┘  └────────────┘  │
│                                                  │
│  Scoring: APY + Liquidity − Risk − Cost          │
│                                                  │
│  Capital allocation → Highest-scoring strategy  │
│  Withdrawals → Worst-performing strategy first  │
└──────────────────────────────────────────────────┘
```

### Repository Structure

```text
/
├── Smart-Contract/
│   ├── src/
│   │   ├── Vault.sol              # Core ERC-4626 vault
│   │   ├── Strategy.sol           # Mock strategy implementation
│   │   ├── Token.sol              # Mock ERC-20 underlying asset
│   │   └── ReentrantAttack.sol    # Reentrancy attack test contract
│   │
│   ├── test/
│   │   ├── Vault_aggregator.t.sol # Unit, fuzz and security tests
│   │   └── invarient/
│   │       ├── handler.sol        # Randomized protocol interactions
│   │       └── Invarient.t.sol    # Protocol invariant properties
│   │
│   ├── script/                    # Deployment scripts
│   ├── lib/                       # Foundry dependencies
│   ├── foundry.toml
│   └── foundry.lock
│
└── vault-client/                  # Optional Web3 frontend
```

### Contracts

| Contract | Responsibility |
|---|---|
| `Vault.sol` | Core ERC-4626 vault. Handles deposits, withdrawals, share accounting, fees, and strategy allocation. |
| `Strategy.sol` | Mock strategy implementing `IStrategy`, with controllable profit and loss simulation. |
| `Token.sol` | Mock ERC-20 token (MTK) used as the vault's underlying asset in testing. |
| `ReentrantAttack.sol` | Attack contract used to test reentrancy protection. |

---

## How It Works

### 1. Deposits and Share Issuance

When a user deposits assets, the vault first settles any accrued management fees by minting shares to the owner. It then calculates the shares owed to the depositor using the current exchange rate.

Conceptually:

```text
shares = assets × totalSupply / totalAssets
```

The actual implementation uses OpenZeppelin's ERC-4626 conversion mechanism, including virtual assets and shares.

This ensures that accrued management fees are reflected in the share accounting before new depositors enter the vault.

### 2. ERC-4626 Inflation Attack Protection

ERC-4626 vaults can be vulnerable to first-depositor inflation attacks.

In a typical attack, an attacker:
1. Makes a very small initial deposit.
2. Donates additional assets directly to the vault.
3. Inflates the apparent share price.
4. Causes a subsequent depositor to receive fewer shares than expected, potentially rounding their deposit down to zero.

This vault uses a decimals offset of `3` to mitigate this attack through OpenZeppelin's virtual asset and virtual share mechanism.

```solidity
function _decimalsOffset() internal pure override returns (uint8) {
    return 3;
}
```

The conversion mechanism conceptually uses:

```text
shares = assets × (totalSupply + 10³)
         / (totalAssets + 1)
```

The virtual quantities make donation-based share price manipulation substantially more expensive and reduce the effectiveness of the classic first-depositor inflation attack.

An adversarial test models the attack sequence and verifies that the victim receives non-zero shares with non-zero asset value.

### 3. Strategy Scoring and Rebalancing

Each registered strategy exposes four performance metrics through the `IStrategy` interface:

```solidity
function apy() external view returns (uint256);

function riskScore() external view returns (uint256);

function liquidityScore() external view returns (uint256);

function cost() external view returns (uint256);
```

The vault evaluates strategies using:

```text
score = apy + liquidityScore - riskScore - cost
```

- Higher APY increases the score.
- Higher liquidity increases the score.
- Higher risk decreases the score.
- Higher operational cost decreases the score.

The strategy with the highest score becomes the active strategy, identified by `activeStrategyId`.

The complete ranking is maintained in `strategyOrder`, ordered from worst to best. This ranking is also used by the withdrawal mechanism.

`rebalance()` is permissionless. Anyone can call it to recalculate the strategy ranking without requiring an owner transaction.

### 4. Capital Deployment

The owner calls `invest()` to deploy idle capital.

The vault:

1. Calls `rebalance()` to update the strategy ranking.
2. Calculates 70% of its available idle balance.
3. Approves the active strategy for exactly the investment amount using `forceApprove`.
4. Calls the strategy's investment function.
5. Verifies the actual token balance change to ensure the approved amount was consumed.
6. Revokes the strategy allowance after the operation.

The vault retains the remaining 30% as an idle liquidity buffer.

This reduces the need to interact with strategies for smaller withdrawals, although the available buffer does not guarantee that every withdrawal can be serviced without strategy interaction.

### 5. Withdrawals

Withdrawals first use the vault's available idle assets.

If the idle balance is insufficient, the vault retrieves the remaining amount from registered strategies in worst-to-best order.

Conceptually:

```text
if (vaultBalance < requestedAssets) {
    for each strategy (worst → best) {
        needed = requestedAssets - vaultBalance;

        pull min(needed, strategyBalance);

        stop when enough assets are available;
    }
}
```

The vault tracks actual received amounts using before-and-after token balance checks rather than assuming a strategy always returns the requested amount.

This prioritizes retaining capital in higher-ranked strategies for as long as possible.

### 6. Management Fee

The vault charges an annual management fee expressed in basis points.

For example:

```text
200 basis points = 2% annually
```

Rather than transferring underlying assets, the vault collects fees by minting additional shares to the owner.

The conceptual time-weighted fee calculation is:

```text
annualFee = totalSupply × managementFee / 10,000

feeAmount = annualFee × timeElapsed / 365 days
```

Fee settlement occurs before user-facing ERC-4626 operations, ensuring that accrued fees are reflected in the share accounting.

Minting shares instead of transferring tokens allows fee collection even when the vault has little or no idle liquidity.

---

## IStrategy Interface

Every strategy integrated with the vault must implement the following interface:

```solidity
interface IStrategy {
    function invest(uint256 amount) external;

    function withdraw(uint256 amount)
        external
        returns (uint256);

    function apy() external view returns (uint256);

    function riskScore() external view returns (uint256);

    function liquidityScore() external view returns (uint256);

    function cost() external view returns (uint256);

    function totalAssets(address owner)
        external
        view
        returns (uint256);
}
```

This abstraction separates the vault's accounting and allocation logic from individual strategy implementations.

Potential integrations include:
- Lending protocols.
- Liquidity provider positions.
- Staking strategies.
- Other ERC-20-compatible yield-generating protocols.

The current implementation uses three registered mock strategies to demonstrate the architecture.

---

## Key Functions

### Vault

| Function | Access | Description |
|---|---|---|
| `deposit(assets, receiver)` | Public | Deposits assets and issues vault shares. |
| `mint(shares, receiver)` | Public | Mints a specified number of shares. |
| `withdraw(assets, receiver, owner)` | Public | Withdraws an exact asset amount. |
| `redeem(shares, receiver, owner)` | Public | Redeems shares for their corresponding asset value. |
| `invest()` | Owner | Deploys 70% of idle assets to the highest-ranked strategy. |
| `rebalance()` | Public | Recalculates strategy scores and ranking. |
| `setStrategies(strats)` | Owner | Registers the three strategies. |
| `setManagementFee(newFee)` | Owner | Updates the annual management fee. |
| `getVaultInfo()` | View | Returns vault information, including assets, supply, exchange rate, and fee. |
| `activeStrategy()` | View | Returns the currently selected strategy address. |

### Strategy

| Function | Description |
|---|---|
| `invest(amount)` | Accepts capital from the vault. |
| `withdraw(amount)` | Returns assets to the vault. |
| `simulateProfit(amount)` | Simulates yield generation for testing. |
| `simulateLoss(amount)` | Simulates a strategy loss for testing. |

The profit and loss simulation functions are intended for the mock strategy and testing environment, not real yield generation.

---

## Security Considerations

The implementation incorporates several security measures:

- **Reentrancy protection:** Uses OpenZeppelin's `ReentrancyGuard` on protected state-changing operations.
- **SafeERC20:** Uses safe token transfer operations to handle non-standard ERC-20 behavior.
- **Approval handling:** Uses `forceApprove` to support tokens with non-standard approval requirements.
- **Exact-amount verification:** Checks token balance changes during capital deployment.
- **Allowance hygiene:** Grants precise strategy allowances and revokes them after investment.
- **Inflation attack mitigation:** Uses ERC-4626 virtual assets and shares through a decimals offset of `3`.
- **Withdrawal prioritization:** Retrieves assets from lower-ranked strategies before higher-ranked strategies.
- **Zero-value validation:** Rejects zero-value operations where required by the implementation.
- **Automated testing:** Includes unit, fuzz, adversarial, and handler-based invariant tests.

These measures reduce common implementation risks but do not replace a professional security audit or the risk assessment required before integrating real external strategies.

---

## Testing

The smart contracts use Foundry for unit testing, fuzz testing, security testing, and invariant testing.

### Unit and Fuzz Testing

The main test suite is located at:

```text
Smart-Contract/test/Vault_aggregator.t.sol
```

It covers core ERC-4626 functionality, strategy management, capital allocation, fee accounting, and withdrawal behavior.

### Inflation Attack Test

The test suite includes an adversarial first-depositor inflation attack scenario.

The test:
1. Makes a minimal initial deposit from an attacker.
2. Donates assets directly to the vault.
3. Simulates a victim depositing into the manipulated vault.
4. Checks that the victim receives non-zero shares with non-zero asset value.
5. Checks that the attacker cannot recover their original deposit and donation in full.

### Invariant Testing

The project includes handler-based invariant testing using Foundry.

```text
Smart-Contract/test/
└── invarient/
    ├── handler.sol
    └── Invarient.t.sol
```

**`handler.sol`**

Defines randomized protocol interactions, including:

- Deposits.
- Withdrawals and redemptions.
- Capital investment.
- Strategy rebalancing.
- Simulated strategy profits and losses.
- Time advancement to exercise management fee accrual.

**`Invarient.t.sol`**

Deploys the vault and mock strategies, configures the handler as the invariant target, and verifies protocol-wide accounting properties across randomized transaction sequences.

#### Invariants Checked

| Invariant | Property |
|---|---|
| Share backing | The value of outstanding shares does not exceed reported vault assets. |
| Asset accounting | `totalAssets()` equals idle assets plus strategy-managed assets. |
| User share backing | Individual user share values do not exceed total vault assets. |
| Withdrawal limits | A user's maximum withdrawable assets do not exceed total vault assets. |
| Strategy accounting | Strategy-managed assets are included in the vault's reported total assets. |

These properties help detect accounting inconsistencies and unexpected behavior across sequences of transactions.

### Running Tests

From the `Smart-Contract` directory:

```bash
# Compile contracts
forge build

# Run all tests
forge test -vv

# Run the main vault test suite
forge test --match-contract vaultAggregatorTest -vvv

# Run invariant tests
forge test --match-contract VaultInvariantTest -vvv

# Run the inflation attack test
forge test --match-test testInflationAttackMitigatedByDecimalsOffset -vvvv
```

The invariant configuration can be adjusted in `foundry.toml`:

```toml
[invariant]
runs = 256
depth = 100
fail_on_revert = false
```

---

## Tech Stack

| Technology | Purpose |
|---|---|
| Solidity `^0.8.20` | Smart contract development |
| OpenZeppelin Contracts | ERC-20, ERC-4626, Ownable, ReentrancyGuard, SafeERC20 |
| Foundry | Compilation, unit testing, fuzz testing, and invariant testing |
| Forge Std | Test utilities, assertions, and invariant handlers |

---

## Local Setup

### Prerequisites

- Git
- Foundry
- Node.js and npm (if using the optional frontend)

### Installation

```bash
git clone <repository-url>

cd <repository-folder>/Smart-Contract
```

Install Foundry dependencies if they are not already included:

```bash
forge install
```

### Build

```bash
forge build
```

### Test

```bash
forge test -vv
```

### Run Invariant Tests

```bash
forge test --match-contract VaultInvariantTest -vvv
```

---

## Design Decisions

### Why a 70/30 Idle Buffer?

Deploying every deposited asset immediately would require strategy interactions for even small withdrawals.

Retaining 30% of idle assets allows the vault to service smaller withdrawals directly when sufficient liquidity is available.

### Why Is Rebalancing Permissionless?

An owner-only rebalancing function would make the protocol dependent on the owner's availability.

Permissionless rebalancing allows users, automated scripts, or other external actors to update the strategy ranking without requiring privileged access.

### Why Mint Shares for Management Fees?

Minting shares avoids the need to transfer underlying tokens to collect fees.

It also allows the fee mechanism to operate when the vault has no idle token balance, while reflecting the fee through share dilution.

### Why Withdraw From the Worst Strategy First?

The withdrawal mechanism prioritizes retrieving assets from lower-ranked strategies.

This helps preserve capital in higher-ranked strategies when withdrawals can be fulfilled without touching every strategy.

### Why Use a Decimals Offset?

ERC-4626 vaults can be vulnerable to donation-based share inflation attacks, particularly when the first deposit is very small.

Using virtual assets and shares through a decimals offset makes the attack substantially more expensive and protects subsequent depositors against the classic first-depositor scenario.

### Why Bubble Sort?

The current implementation uses exactly three registered strategies.

For this small fixed set, bubble sort provides a straightforward and inexpensive way to maintain the ranking without introducing unnecessary algorithmic complexity.

---

## What This Demonstrates

This project demonstrates practical DeFi and smart contract engineering skills:

- Implementing the **ERC-4626 tokenized vault standard**, including `deposit`, `mint`, `withdraw`, and `redeem`.
- Designing a **multi-strategy allocation architecture** using a standardized Solidity interface.
- Implementing **on-chain strategy scoring and ranking** based on yield, liquidity, risk, and cost.
- Developing **time-weighted management fee mechanics** using share dilution.
- Implementing **worst-to-best strategy withdrawal routing**.
- Applying **ERC-4626 inflation attack mitigation** through virtual assets and shares.
- Writing adversarial tests for first-depositor inflation scenarios.
- Building **Foundry unit, fuzz, and invariant tests**.
- Testing protocol behavior across randomized sequences of deposits, withdrawals, investments, strategy losses, and time-dependent fee accrual.
- Applying security-conscious token approval, transfer, and reentrancy protection patterns.

---

## Limitations and Future Improvements

The current project uses mock strategies to demonstrate the allocation architecture. It does not yet represent a production yield aggregator connected to audited external lending or staking protocols.

Potential future improvements include:

- Integrating real lending and yield-generating protocols.
- Adding strategy-specific liquidity and withdrawal constraints.
- Introducing oracle-based performance and risk data.
- Implementing more sophisticated strategy allocation and risk management.
- Expanding invariant properties and testing against malicious strategy implementations.
- Conducting independent smart contract security audits.
- Deploying and monitoring the protocol on a public testnet.

---

## License

MIT
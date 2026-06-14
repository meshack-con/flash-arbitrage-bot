// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

// ================================================================
//  FlashArbitrage.sol
//  Arbitrage ya Atomic kwa kutumia Aave V3 Flashloan
//  DEX: Uniswap V3 ↔ Aerodrome (Base Mainnet)
//  Author: Meshack
// ================================================================

// ── Aave V3 Interfaces ──────────────────────────────────────────
interface IPoolAddressesProvider {
    function getPool() external view returns (address);
}

interface IPool {
    function flashLoanSimple(
        address receiverAddress,
        address asset,
        uint256 amount,
        bytes calldata params,
        uint16 referralCode
    ) external;
}

interface IFlashLoanSimpleReceiver {
    function executeOperation(
        address asset,
        uint256 amount,
        uint256 premium,
        address initiator,
        bytes calldata params
    ) external returns (bool);
}

// ── Uniswap V3 Interface ────────────────────────────────────────
interface IUniswapV3Router {
    struct ExactInputSingleParams {
        address tokenIn;
        address tokenOut;
        uint24  fee;
        address recipient;
        uint256 amountIn;
        uint256 amountOutMinimum;
        uint160 sqrtPriceLimitX96;
    }
    function exactInputSingle(
        ExactInputSingleParams calldata params
    ) external returns (uint256 amountOut);
}

// ── Aerodrome Interface ─────────────────────────────────────────
interface IAeroRouter {
    struct Route {
        address from;
        address to;
        bool    stable;
        address factory;
    }
    function swapExactTokensForTokens(
        uint256        amountIn,
        uint256        amountOutMin,
        Route[] calldata routes,
        address        to,
        uint256        deadline
    ) external returns (uint256[] memory amounts);

    function getAmountsOut(
        uint256          amountIn,
        Route[] calldata routes
    ) external view returns (uint256[] memory amounts);
}

// ── ERC20 Interface ─────────────────────────────────────────────
interface IERC20 {
    function balanceOf(address account) external view returns (uint256);
    function transfer(address to, uint256 amount) external returns (bool);
    function approve(address spender, uint256 amount) external returns (bool);
    function allowance(address owner, address spender) external view returns (uint256);
}

// ================================================================
//  CONTRACT KUU
// ================================================================
contract FlashArbitrage is IFlashLoanSimpleReceiver {

    // ── Mamlaka ─────────────────────────────────────────────────
    address public owner;
    bool    public paused;

    // ── Addresses za Base Mainnet ────────────────────────────────
    address public constant WETH         = 0x4200000000000000000000000000000000000006;
    address public constant USDC         = 0x833589fCD6eDb6E08f4c7C32D4f71b54bdA02913;
    address public constant UNI_ROUTER   = 0x2626664c2603336E57B271c5C0b26F421741e481;
    address public constant AERO_ROUTER  = 0xcF77a3Ba9A5CA399B7c97c74d54e5b1Beb874E43;
    address public constant AERO_FACTORY = 0x420DD381b31aEf6683db6B902084cB0FFECe40Da;

    // Aave V3 — Base Mainnet
    IPoolAddressesProvider public constant ADDRESSES_PROVIDER =
        IPoolAddressesProvider(0xE20fCBDBffc4Dd138CE8b2E6Fbb6cb49777AD64b);

    // ── Mipaka ya Usalama ────────────────────────────────────────
    uint256 public constant MAX_LOAN   = 100 ether;
    uint256 public constant MIN_PROFIT = 0.001 ether;

    // ── Events ───────────────────────────────────────────────────
    event ArbitrageExecuted(
        uint8   indexed direction,
        uint24  indexed feeTier,
        uint256 amountIn,
        uint256 profit,
        uint256 timestamp
    );
    event Withdrawn(address indexed token, uint256 amount);
    event OwnerChanged(address indexed oldOwner, address indexed newOwner);
    event Paused(bool status);
    event ProfitThresholdMet(uint256 profit, uint256 gasCost);

    // ── Modifiers ────────────────────────────────────────────────
    modifier onlyOwner() {
        require(msg.sender == owner, "FA: Si owner");
        _;
    }

    modifier notPaused() {
        require(!paused, "FA: Contract imesimamishwa");
        _;
    }

    modifier onlyPool() {
        require(
            msg.sender == ADDRESSES_PROVIDER.getPool(),
            "FA: Muitaji si Aave Pool"
        );
        _;
    }

    // ================================================================
    //  CONSTRUCTOR
    // ================================================================
    constructor() {
        owner = msg.sender;
    }

    // ================================================================
    //  HATUA 1 — Bot yako inaitwa hii ili kuanza mzunguko
    // ================================================================
    function startArbitrage(
        uint256 amountWETH,
        uint24  feeTier,
        uint8   direction
    ) external onlyOwner notPaused {
        require(amountWETH > 0,         "FA: amountWETH lazima iwe > 0");
        require(amountWETH <= MAX_LOAN, "FA: Mkopo ni mkubwa sana");
        require(direction <= 1,         "FA: Direction ni 0 au 1 tu");
        require(
            feeTier == 100 || feeTier == 500 || feeTier == 3000,
            "FA: Fee tier si sahihi"
        );

        uint256 expectedProfit = _estimateProfit(amountWETH, feeTier, direction);
        require(expectedProfit >= MIN_PROFIT, "FA: Faida inayotarajiwa ni ndogo");

        bytes memory params = abi.encode(feeTier, direction, expectedProfit);

        IPool pool = IPool(ADDRESSES_PROVIDER.getPool());
        pool.flashLoanSimple(
            address(this),
            WETH,
            amountWETH,
            params,
            0
        );
    }

    // ================================================================
    //  HATUA 2 — Aave inaita hii NDANI ya transaction ile ile (Atomic)
    // ================================================================
    function executeOperation(
        address asset,
        uint256 amount,
        uint256 premium,
        address initiator,
        bytes calldata params
    ) external override onlyPool returns (bool) {

        require(initiator == address(this), "FA: Initiator si contract hii");
        require(asset == WETH,              "FA: Asset si WETH");

        (uint24 feeTier, uint8 direction, uint256 expectedProfit) =
            abi.decode(params, (uint24, uint8, uint256));

        uint256 amountOwed = amount + premium;

        if (direction == 0) {
            // BUY Uniswap → SELL Aerodrome
            // WETH → USDC (Uniswap) → WETH (Aerodrome)
            _swapUniV3(WETH, USDC, amount, feeTier, 0);
            uint256 usdcReceived = IERC20(USDC).balanceOf(address(this));
            require(usdcReceived > 0, "FA: Uniswap swap ilishindwa");
            _swapAero(USDC, WETH, usdcReceived, 0);
        } else {
            // BUY Aerodrome → SELL Uniswap
            // WETH → USDC (Aerodrome) → WETH (Uniswap)
            _swapAero(WETH, USDC, amount, 0);
            uint256 usdcReceived = IERC20(USDC).balanceOf(address(this));
            require(usdcReceived > 0, "FA: Aerodrome swap ilishindwa");
            _swapUniV3(USDC, WETH, usdcReceived, feeTier, 0);
        }

        uint256 wethAfter = IERC20(WETH).balanceOf(address(this));
        require(
            wethAfter >= amountOwed,
            "FA: WETH haitoshi kulipa mkopo - arbitrage haikufaa"
        );

        uint256 profit = wethAfter - amountOwed;
        require(profit >= MIN_PROFIT, "FA: Faida ni ndogo sana");

        // Lipa Aave mkopo + ada
        IERC20(WETH).approve(address(ADDRESSES_PROVIDER.getPool()), amountOwed);

        emit ArbitrageExecuted(direction, feeTier, amount, profit, block.timestamp);
        emit ProfitThresholdMet(profit, tx.gasprice * gasleft());

        return true;
    }

    // ================================================================
    //  INTERNAL — Uniswap V3 Swap
    // ================================================================
    function _swapUniV3(
        address tokenIn,
        address tokenOut,
        uint256 amountIn,
        uint24  fee,
        uint256 minOut
    ) internal returns (uint256 amountOut) {
        IERC20(tokenIn).approve(UNI_ROUTER, amountIn);
        amountOut = IUniswapV3Router(UNI_ROUTER).exactInputSingle(
            IUniswapV3Router.ExactInputSingleParams({
                tokenIn:           tokenIn,
                tokenOut:          tokenOut,
                fee:               fee,
                recipient:         address(this),
                amountIn:          amountIn,
                amountOutMinimum:  minOut,
                sqrtPriceLimitX96: 0
            })
        );
    }

    // ================================================================
    //  INTERNAL — Aerodrome Swap
    // ================================================================
    function _swapAero(
        address tokenIn,
        address tokenOut,
        uint256 amountIn,
        uint256 minOut
    ) internal returns (uint256 amountOut) {
        IERC20(tokenIn).approve(AERO_ROUTER, amountIn);

        IAeroRouter.Route[] memory routes = new IAeroRouter.Route[](1);
        routes[0] = IAeroRouter.Route({
            from:    tokenIn,
            to:      tokenOut,
            stable:  false,
            factory: AERO_FACTORY
        });

        uint256[] memory amounts = IAeroRouter(AERO_ROUTER).swapExactTokensForTokens(
            amountIn,
            minOut,
            routes,
            address(this),
            block.timestamp + 60
        );

        amountOut = amounts[amounts.length - 1];
    }

    // ================================================================
    //  INTERNAL VIEW — Kadiria faida kabla ya tx
    // ================================================================
    function _estimateProfit(
        uint256 amountIn,
        uint24  feeTier,
        uint8   direction
    ) internal view returns (uint256 estimatedProfit) {
        uint256 aavePremium = (amountIn * 5) / 10000;
        uint256 amountOwed  = amountIn + aavePremium;

        IAeroRouter.Route[] memory aeroRoutes = new IAeroRouter.Route[](1);

        if (direction == 0) {
            aeroRoutes[0] = IAeroRouter.Route({
                from: USDC, to: WETH, stable: false, factory: AERO_FACTORY
            });
        } else {
            aeroRoutes[0] = IAeroRouter.Route({
                from: WETH, to: USDC, stable: false, factory: AERO_FACTORY
            });
        }

        try IAeroRouter(AERO_ROUTER).getAmountsOut(amountIn, aeroRoutes)
            returns (uint256[] memory amounts)
        {
            uint256 aeroOut = amounts[amounts.length - 1];
            if (aeroOut > amountOwed) {
                estimatedProfit = aeroOut - amountOwed;
            }
        } catch {
            estimatedProfit = 0;
        }
    }

    // ================================================================
    //  PUBLIC VIEW — Angalia profitability bila gas
    // ================================================================
    function checkProfitability(
        uint256 amountIn,
        uint24  feeTier,
        uint8   direction
    ) external view returns (
        bool    profitable,
        uint256 profit,
        uint256 amountOwed
    ) {
        uint256 aavePremium = (amountIn * 5) / 10000;
        amountOwed  = amountIn + aavePremium;
        profit      = _estimateProfit(amountIn, feeTier, direction);
        profitable  = profit >= MIN_PROFIT;
    }

    // ================================================================
    //  OWNER FUNCTIONS
    // ================================================================
    function withdraw(address token) external onlyOwner {
        uint256 balance = IERC20(token).balanceOf(address(this));
        require(balance > 0, "FA: Hakuna tokens za kutoa");
        require(IERC20(token).transfer(owner, balance), "FA: Transfer imeshindwa");
        emit Withdrawn(token, balance);
    }

    function withdrawMultiple(address[] calldata tokens) external onlyOwner {
        for (uint256 i = 0; i < tokens.length; i++) {
            uint256 balance = IERC20(tokens[i]).balanceOf(address(this));
            if (balance > 0) {
                IERC20(tokens[i]).transfer(owner, balance);
                emit Withdrawn(tokens[i], balance);
            }
        }
    }

    function setPaused(bool _paused) external onlyOwner {
        paused = _paused;
        emit Paused(_paused);
    }

    function transferOwnership(address newOwner) external onlyOwner {
        require(newOwner != address(0), "FA: Owner mpya si valid");
        require(newOwner != owner,      "FA: Ni owner tayari");
        emit OwnerChanged(owner, newOwner);
        owner = newOwner;
    }

    function getBalance(address token) external view returns (uint256) {
        return IERC20(token).balanceOf(address(this));
    }

    function getPool() external view returns (address) {
        return ADDRESSES_PROVIDER.getPool();
    }

    receive() external payable {}
}
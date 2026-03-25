// SPDX-License-Identifier: MIT
pragma solidity 0.8.19;

import {DecentralizedStableCoin} from "../../src/DecentralizedStableCoin.sol";
import {HelperConfig} from "../../script/HelperConfig.s.sol";
import {StdInvariant} from "forge-std/StdInvariant.sol";
import {DeployDSC} from "../../script/DeployDSC.s.sol";
import {DSCEngine} from "../../src/DSCEngine.sol";
import {ERC20Mock} from "../mocks/ERC20Mock.sol";
import {Test, console} from "forge-std/Test.sol";
import {Handler} from "./Handler.t.sol";
import {HandlerRemake} from "./HandlerRemake.t.sol";
import {HandlerCalledByMsgSender} from "./HandlerCalledByMsgSender.t.sol";

contract Invariants is StdInvariant, Test {
    DeployDSC deployer;
    DSCEngine engine;
    DecentralizedStableCoin dsc;
    HelperConfig config;
    Handler handler;
    HandlerCalledByMsgSender handlerSender;
    HandlerRemake remake;

    address weth;
    address wbtc;
    address wethUsdPriceFeed;
    address wbtcUsdPriceFeed;

    function setUp() public {
        deployer = new DeployDSC();
        (dsc, engine, config) = deployer.run();
        (wethUsdPriceFeed, wbtcUsdPriceFeed, weth, wbtc,) = config.activeNetworkConfig();
        handler = new Handler(engine, dsc, config, weth, wbtc, wethUsdPriceFeed, wbtcUsdPriceFeed);
        handlerSender = new HandlerCalledByMsgSender(engine, dsc, config, weth, wbtc, wethUsdPriceFeed, wbtcUsdPriceFeed);
        remake = new HandlerRemake(engine, dsc, config, weth, wbtc, wethUsdPriceFeed, wbtcUsdPriceFeed);
        // targetContract(address(handler)); // <== this works
        // targetContract(address(handlerSender));  //*-------------------------------- remember to not fix this ------------------------------*/
        targetContract(address(remake));
    }

    function invariant_prootocolMustHaveMoreValueThanTotalSupply() public view{
        uint256 totalWeth = ERC20Mock(weth).balanceOf(address(engine));
        uint256 totalWbtc = ERC20Mock(wbtc).balanceOf(address(engine));

        uint256 totalWethhUsd = engine.getUsdValue(weth, totalWeth);
        uint256 totalWbtcUsd = engine.getUsdValue(wbtc, totalWbtc);

        uint256 totalValueInUsd = totalWethhUsd + totalWbtcUsd;
        uint256 totalDscMinted = dsc.totalSupply();

        console.log("total collateral value in usd", totalValueInUsd);
        console.log("total dsc minted", totalDscMinted);
        console.log("total weth", ERC20Mock(weth).balanceOf(address(engine)));
        console.log("total wbtc", ERC20Mock(wbtc).balanceOf(address(engine)));
        console.log("mintcalled", remake.totalCalled());
        console.log("health factor before liquidation (should be 1e18 - 1)", remake.healthFactorBeforeLiquidate());
        console.log("health factor after liquidation", remake.healthFactorAfterLiquidate());
        
        assert(totalValueInUsd >= totalDscMinted);
    }
}
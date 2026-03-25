// // SPDX-License-Identifier: MIT
// pragma solidity 0.8.19;

// import {DecentralizedStableCoin} from "../../src/DecentralizedStableCoin.sol";
// // import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
// import {HelperConfig} from "../../script/HelperConfig.s.sol";
// import {DeployDSC} from "../../script/DeployDSC.s.sol";
// import {DSCEngine} from "../../src/DSCEngine.sol";
// import {ERC20Mock} from "../mocks/ERC20Mock.sol";
// import {Test, console} from "forge-std/Test.sol";
// import {StdInvariant} from "forge-std/StdInvariant.sol";

// contract OpenInvariants is StdInvariant, Test {
//     DeployDSC deployer;
//     DSCEngine engine;
//     DecentralizedStableCoin dsc;
//     HelperConfig config;
//     address weth;
//     address wbtc;
//     address wethUsdPriceFeed;
//     address wbtcUsdPriceFeed;

//     // address[] temporaryCollateralAddress;
//     // address[] temporarypriceFeedAddress;

//     // address public user = makeAddr("user");
//     // uint256 public constant AMOUNT_COLLATERAL = 10 ether;
    
//     function setUp() public {
//         deployer = new DeployDSC();
//         (dsc, engine, config) = deployer.run();
//         (wethUsdPriceFeed, wbtcUsdPriceFeed, weth, wbtc,) = config.activeNetworkConfig();
//         // ERC20Mock(weth).mint(user, 100 ether);
//         // ERC20Mock(wbtc).mint(user, 100 ether);
//         targetContract(address(engine));
//     }

//     function invariant_prootocolMustHaveMoreValueThanTotalSUpply() public view {
        // uint256 totalWeth = ERC20Mock(weth).balanceOf(address(engine));
        // uint256 totalWbtc = ERC20Mock(wbtc).balanceOf(address(engine));

        // uint256 totalWethhUsd = engine.getUsdValue(weth, totalWeth);
        // uint256 totalWbtcUsd = engine.getUsdValue(wbtc, totalWbtc);

        // uint256 totalValueInUsd = totalWethhUsd + totalWbtcUsd;
        // uint256 totalDscMinted = dsc.totalSupply();

        // console.log(totalValueInUsd);
        // console.log(totalDscMinted);

        // assert(totalValueInUsd >= totalDscMinted);
//     }
// }
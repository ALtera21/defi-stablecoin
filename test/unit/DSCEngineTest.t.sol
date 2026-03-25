// SPDX-License-Identifier: MIT
pragma solidity 0.8.19;

import {DecentralizedStableCoin} from "../../src/DecentralizedStableCoin.sol";
// import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {MockV3Aggregator} from "../mocks/MockV3Aggregator.sol";
import {HelperConfig} from "../../script/HelperConfig.s.sol";
import {DeployDSC} from "../../script/DeployDSC.s.sol";
import {DSCEngine} from "../../src/DSCEngine.sol";
import {ERC20Mock} from "../mocks/ERC20Mock.sol";
import {Test, console} from "forge-std/Test.sol";

contract CounterTest is Test {
    DeployDSC deployer;
    DSCEngine engine;
    DecentralizedStableCoin dsc;
    HelperConfig config;
    address weth;
    address wbtc;
    address wethUsdPriceFeed;
    address wbtcUsdPriceFeed;

    address[] temporaryCollateralAddress;
    address[] temporarypriceFeedAddress;

    address public user = makeAddr("user");
    address public liquidator = makeAddr("liquidator");
    uint256 public constant AMOUNT_COLLATERAL = 10 ether;
    
    function setUp() public {
        deployer = new DeployDSC();
        (dsc, engine, config) = deployer.run();
        (wethUsdPriceFeed, wbtcUsdPriceFeed, weth, wbtc,) = config.activeNetworkConfig();
        ERC20Mock(weth).mint(user, 100 ether);
        ERC20Mock(wbtc).mint(user, 100 ether);        
        ERC20Mock(weth).mint(liquidator, 100 ether);
        ERC20Mock(wbtc).mint(liquidator, 100 ether);
    }

    modifier depositWethAndWbtc() {
        _deposit();
        _;
    }

    function _deposit() public {
        vm.startPrank(user);
        ERC20Mock(weth).approve(address(engine), AMOUNT_COLLATERAL);
        ERC20Mock(wbtc).approve(address(engine), AMOUNT_COLLATERAL);
        engine.depositCollateral(weth, AMOUNT_COLLATERAL);
        engine.depositCollateral(wbtc, AMOUNT_COLLATERAL);
    }

    function testRevertIfTokenLengthDoesntMatchpriceFeeds() public {
        temporaryCollateralAddress = [weth];
        temporarypriceFeedAddress = [wethUsdPriceFeed, wbtcUsdPriceFeed];

        vm.expectRevert(DSCEngine.DSCEngine__CollateralAddressesAndPriceFeedAddressesMustBeSameLength.selector);
        new DSCEngine(temporaryCollateralAddress, temporarypriceFeedAddress, address(dsc));

        temporaryCollateralAddress = new address[](0);
        temporarypriceFeedAddress = new address[](0);

        // delete temporaryCollateralAddress;
        // delete temporarypriceFeedAddress;

        vm.expectRevert(DSCEngine.DSCEngine__CollateralAddressesAndPriceFeedAddressesMustBeSameLength.selector);
        new DSCEngine(temporaryCollateralAddress, temporarypriceFeedAddress, address(dsc));

        temporaryCollateralAddress = [weth, wbtc];
        temporarypriceFeedAddress = [wethUsdPriceFeed, wbtcUsdPriceFeed];
        vm.expectRevert(DSCEngine.DSCEngine__CollateralAddressesAndPriceFeedAddressesMustBeSameLength.selector);
        new DSCEngine(temporaryCollateralAddress, temporarypriceFeedAddress, address(0));
    }

    function testGetUsdValue() public view{
       uint256 actualAmount = engine.getUsdValue(weth, AMOUNT_COLLATERAL);
       uint256 expectedAmount = 20_000e18; // 2000(from mocks) * 10
       assertEq(expectedAmount, actualAmount);
    }

    function testGetTokenAmountFromUsd() public view{
        uint256 usdAmount = 100 ether;
        uint256 expectedWeth = 0.05 ether;

        uint256 actualWeth = engine.getTokenAmountFromUsd(weth, usdAmount);
        assertEq(expectedWeth, actualWeth);
    }

    function testRevertsIfCollateralZero() public {
        vm.startPrank(user);
        ERC20Mock(weth).approve(address(engine), AMOUNT_COLLATERAL);

        vm.expectRevert(DSCEngine.DSCEngine__NeedsMoreThanZero.selector);
        engine.depositCollateral(weth, 0);
    }

    function testRevertWithUnapporvedCollateral() public {
        ERC20Mock ranToken = new ERC20Mock("RAN", "RAN", user, AMOUNT_COLLATERAL);
        vm.startPrank(user);
        vm.expectRevert(DSCEngine.DSCEngine__TokenCollateralNotAllowed.selector);
        engine.depositCollateral(address(ranToken), 1 ether);
    }

    function testCanDepositCollateralAndGetAccountInfo() public depositWethAndWbtc{
        (uint256 totalDscMinted, uint256 totalCollateralValueInUsd) = engine.getAccountInformation(user);
        uint256 expectedDscMinted = 0;
        uint256 expectedCollateralValueInUsd = 10 * 2000e18 * 2;

        assertEq(expectedDscMinted, totalDscMinted);
        assertEq(expectedCollateralValueInUsd, totalCollateralValueInUsd);
    }

    function testLiquidationCalculation() public depositWethAndWbtc {
        (, uint256 totalCollateralValueInUsd) = engine.getAccountInformation(user);
        console.log(totalCollateralValueInUsd);

        uint256 maxMinDsc = totalCollateralValueInUsd / 2;

        vm.startPrank(user);
        engine.mintDsc(maxMinDsc);
        vm.stopPrank();

        (uint256 dscMinted, ) = engine.getAccountInformation(user);
        console.log("minted dsc", dscMinted);

        console.log("goo hf",engine.getHealthFactor(user));

        uint256 totalCollateralValueNeededForLiquidationToHappened = (maxMinDsc * (1e18 - 1)) * 2 / 1e18;
        uint256 theValueInUsdNeededToBeRemovedForLiquidationToBeSuccessfull = (totalCollateralValueInUsd - totalCollateralValueNeededForLiquidationToHappened);

        console.log("the collateral value needed for liqudiation", totalCollateralValueNeededForLiquidationToHappened);
        console.log("the value needed to be removed for liqudiatiron", theValueInUsdNeededToBeRemovedForLiquidationToBeSuccessfull);

        uint256 BadCollateralvalueInUsd = 0;

        console.log("hf of 1e18 -1", engine.calculateHealthfactor(dscMinted, 39999999999999999960000));

        BadCollateralvalueInUsd = 20_000e18 - theValueInUsdNeededToBeRemovedForLiquidationToBeSuccessfull;
        int256 priceforbad = _calculatePriceNeededToMakeABadPrice(BadCollateralvalueInUsd, 10 ether);
        
        vm.startPrank(liquidator);
        ERC20Mock(weth).approve(address(engine), AMOUNT_COLLATERAL);
        ERC20Mock(wbtc).approve(address(engine), AMOUNT_COLLATERAL);
        engine.depositCollateral(weth, AMOUNT_COLLATERAL);
        engine.depositCollateral(wbtc, AMOUNT_COLLATERAL);
        
        engine.mintDsc(maxMinDsc);
        vm.stopPrank();
        
        (uint256 liqudiatorDsc, uint256 totalCollateralvalueLiqudiator) = engine.getAccountInformation(user);
        
        console.log(liqudiatorDsc);
        console.log(totalCollateralvalueLiqudiator);
        
        _updateMockAnswers(wethUsdPriceFeed, priceforbad);

        vm.startPrank(liquidator);
        dsc.approve(address(engine), maxMinDsc);
        engine.iThinkABetterliquidateV3(user);
        vm.stopPrank();
    }

    function _calculatePriceNeededToMakeABadPrice(uint256 _badCollateralvalue, uint256 _collateralTokenAmount) private pure returns (int256){
        uint256 badPriceToGetBadWethvalue = ((_badCollateralvalue * 1e18) / _collateralTokenAmount) / 1e10;
        return int256(badPriceToGetBadWethvalue);
    }

    function _updateMockAnswers(address _priceFeed, int256 _updatedPrice) private {
        MockV3Aggregator(_priceFeed).updateAnswer(_updatedPrice);
    }

    function _resetMockPrice() private {
        MockV3Aggregator(wethUsdPriceFeed).updateAnswer(2000e18);
        MockV3Aggregator(wbtcUsdPriceFeed).updateAnswer(2000e18);
    }
}

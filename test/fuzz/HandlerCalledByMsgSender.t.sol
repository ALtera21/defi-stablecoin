// SPDX-License-Identifier: MIT
pragma solidity 0.8.19;

import {DecentralizedStableCoin} from "../../src/DecentralizedStableCoin.sol";
import {HelperConfig} from "../../script/HelperConfig.s.sol";
import {StdInvariant} from "forge-std/StdInvariant.sol";
import {DSCEngine} from "../../src/DSCEngine.sol";
import {ERC20Mock} from "../mocks/ERC20Mock.sol";
import {Test, console} from "forge-std/Test.sol";

contract HandlerCalledByMsgSender is StdInvariant, Test {
    DSCEngine engine;
    DecentralizedStableCoin dsc;
    HelperConfig config;

    address weth;
    address wbtc;
    address wethUsdPriceFeed;
    address wbtcUsdPriceFeed;

    uint256 public totalCallled;
    address[] public usersDeposited;

    constructor(
        DSCEngine _engine,
        DecentralizedStableCoin _dsc,
        HelperConfig _config,
        address _weth,
        address _wbtc,
        address _wethUsdPriceFeed,
        address _wbtcUsdPriceFeed
    ) {
        engine = _engine;
        dsc = _dsc;
        config = _config;
        weth = _weth;
        wbtc = _wbtc;
        wethUsdPriceFeed = _wethUsdPriceFeed;
        wbtcUsdPriceFeed = _wbtcUsdPriceFeed;
    }

    function depositCollateral(uint256 _collateralAddressSeed, uint256 _collateralAmount) public {
        address collateralAddress;
        if ((_collateralAddressSeed % 2) == 0) {
            collateralAddress = weth;
        } else {
            collateralAddress = wbtc;
        }

        uint256 max = type(uint96).max;
        _collateralAmount = bound(_collateralAmount, 1, max);

        vm.startPrank(msg.sender);
        ERC20Mock(collateralAddress).mint(msg.sender, _collateralAmount);
        ERC20Mock(collateralAddress).approve(address(engine), _collateralAmount);
        engine.depositCollateral(collateralAddress, _collateralAmount);
        usersDeposited.push(msg.sender);
        vm.stopPrank();
    }

    function redeemCollateral(uint256 _collateralAddressSeed, uint256 _collateralAmount) public {
        address collateralAddress;
        if ((_collateralAddressSeed % 2) == 0) {
            collateralAddress = weth;
        } else {
            collateralAddress = wbtc;
        }

        // madness ahead
        (uint256 totalDscMinted, uint256 totalCollateralInUsd) = engine.getAccountInformation(msg.sender);
        uint256 collateralAmount = engine.getAccountCollateralAmountForSpecificCollateral(msg.sender, collateralAddress);
        vm.assume(collateralAmount > 0);

        uint256 collateralAmountInUSd =
            engine.getAccountCollateralValueForSpecificCollateral(msg.sender, collateralAddress);

        uint256 totalCollateralNotInUsd = engine.getTokenAmountFromUsd(collateralAddress, collateralAmountInUSd);
        vm.assume(totalCollateralNotInUsd > _collateralAmount);

        int256 max = int256(totalCollateralNotInUsd) - int256(_collateralAmount);
        vm.assume(max >= 0);
        _collateralAmount = bound(_collateralAmount, 0, uint256(max));
        vm.assume(_collateralAmount != 0);

        uint256 hfBeforeRedeeming = engine.calculateHealthfactor(totalDscMinted, totalCollateralInUsd);
        vm.assume(hfBeforeRedeeming >= 1e18);

        uint256 collateralvalueInUsdAfterRedeeming =
            totalCollateralInUsd - engine.getUsdValue(collateralAddress, _collateralAmount);
        uint256 hfAfterRedeeming = engine.calculateHealthfactor(totalDscMinted, collateralvalueInUsdAfterRedeeming);
        vm.assume(hfAfterRedeeming >= 1e18);

        vm.startPrank(msg.sender);
        engine.redeemCollateral(collateralAddress, _collateralAmount);
        vm.stopPrank();
    }

    /**
     * ========================================================================
     * i had no idea why fuzzer never called these functions
     *========================================================================*
     */
    function mintDsc(uint256 _amountDscToMint, uint256 _minterSeed) public {
        totalCallled++;  // <====================================================================================== Litteraly checked if this is being called or not

        uint256 minterLength = usersDeposited.length;
        vm.assume(minterLength > 0);
        uint256 minterindex = _minterSeed % minterLength;
        (uint256 totalDscMinted, uint256 totalCollateralInUsd) =
            engine.getAccountInformation(usersDeposited[minterindex]);

        int256 max = (int256(totalCollateralInUsd) / 2) - int256(totalDscMinted);
        vm.assume(max >= 0);
        _amountDscToMint = bound(_amountDscToMint, 0, uint256(max));
        vm.assume(_amountDscToMint != 0);
        uint256 getHf = engine.getHealthFactor(usersDeposited[minterindex]);
        vm.assume(getHf >= 1e18);

        vm.startPrank(usersDeposited[minterindex]);
        engine.mintDsc(_amountDscToMint);
        vm.stopPrank();
    }
}

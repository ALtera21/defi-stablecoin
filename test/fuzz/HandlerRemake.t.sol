// SPDX-License-Identifier: MIT
pragma solidity 0.8.19;

import {DecentralizedStableCoin} from "../../src/DecentralizedStableCoin.sol";
import {MockV3Aggregator} from "../mocks/MockV3Aggregator.sol";
import {HelperConfig} from "../../script/HelperConfig.s.sol";
import {DSCEngine} from "../../src/DSCEngine.sol";
import {ERC20Mock} from "../mocks/ERC20Mock.sol";
import {Test, console} from "forge-std/Test.sol";

/**
 * =======================================================================================================================
 *                                                      ABOUT
 * @title          : HandlerRemake
 * @author         : ALtera21
 * @notice         : This is the cleaner version of handler that i made to make myself understand what is going on.
 * @notice         : this is a very `fail_on_revert = true` invariant, so it is heavily restricted.
 *=======================================================================================================================*
 */
contract HandlerRemake is Test {
    DSCEngine engine;
    DecentralizedStableCoin dsc;
    HelperConfig config;
    address weth;
    address wbtc;
    address wethUsdPriceFeed;
    address wbtcUsdPriceFeed;

    ERC20Mock wethCon;
    ERC20Mock wbtcCon;
    address[] msgSender;

    uint256 public totalCalled;
    uint256 public healthFactorBeforeLiquidate;
    uint256 public healthFactorAfterLiquidate;

    address liquidator;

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

        wethCon = ERC20Mock(weth);
        wbtcCon = ERC20Mock(weth);

        liquidator = makeAddr("liquidator");
    }

    /**
     * ========================================================================
     **                           depositPathway()
     *?  deposit a collateral with specific requirements
     *@param _collateralAddressSeed random number will be provided by invariant test and it will regenerate a random collateralAddress
     *@param _collateralAmountToDeposit the amount of collateral the invariant will input
     *========================================================================*
     */
    function depositPathway(uint256 _collateralAddressSeed, uint256 _collateralAmountToDeposit) public {
        /*================================ choosing a random collateralAddress ==============================*/

        uint256 collateralAddressIndex = _collateralAddressSeed % 2; // <== There are 2 collateral in total, weth and wbtc
        address collateralAddress = engine.getCollateralAddress(collateralAddressIndex);

        /*========================================================================*/
        /*================================ bound the _collateralAmountToDeposit so no overflow when the function being called multiple time ==============================*/
        
        _collateralAmountToDeposit = bound(_collateralAmountToDeposit, 1, type(uint96).max);

        /*========================================================================*/
        /*================================ give the invariants money and approve the transfer ==============================*/

        vm.startPrank(msg.sender);
        // wethCon.mint(msg.sender, _collateralAmountToDeposit);            // Somehow all of these wont work
        // wbtcCon.mint(msg.sender, _collateralAmountToDeposit);            //
        // wethCon.approve(address(engine), _collateralAmountToDeposit);    //
        // wbtcCon.approve(address(engine), _collateralAmountToDeposit);    //

        ERC20Mock(collateralAddress).mint(msg.sender, _collateralAmountToDeposit);
        ERC20Mock(collateralAddress).approve(address(engine), _collateralAmountToDeposit);
        vm.stopPrank();

        /*========================================================================*/
        /*================================ deposit the collateral and write down everyone that had deposited==============================*/

        vm.startPrank(msg.sender);
        engine.depositCollateral(collateralAddress, _collateralAmountToDeposit);
        vm.stopPrank();

        msgSender.push(msg.sender);

        /*========================================================================*/
    }

    /**
     * ========================================================================
     **                           redeemPathway()
     *?  redeeming a collateral with a specific requirement
     * @param _collateralAddressSeed random number will be provided by invariant test and it will regenerate a random collateralAddress
     * @param _msgSenderSeed the sender that being chosen from already deposited user
     * @param _collateralAmountToRedeem the amount of collateral to redeem
     *========================================================================*
     */
    function redeemPathway(uint256 _collateralAddressSeed, uint256 _msgSenderSeed, uint256 _collateralAmountToRedeem)
        public
    {
        /*================================ choosing a random collateralAddress ==============================*/

        uint256 collateralAddressIndex = _collateralAddressSeed % 2; // <== There are 2 collateral in total, weth and wbtc
        address collateralAddress = engine.getCollateralAddress(collateralAddressIndex);

        /*========================================================================*/
        /*================================ choosing a random deposited sender ==============================*/

        vm.assume(msgSender.length != 0);
        uint256 msgSenderIndex = _msgSenderSeed % msgSender.length;
        address chosenSender = msgSender[msgSenderIndex];

        /*========================================================================*/
        /*================================ bound the _collateralAmountToRedeem so no overflow when the function being called multiple time ==============================*/

        uint256 collateralAmountHadforSpecificCollateral =
            engine.getAccountCollateralAmountForSpecificCollateral(chosenSender, collateralAddress);
        _collateralAmountToRedeem = bound(_collateralAmountToRedeem, 0, collateralAmountHadforSpecificCollateral);
        vm.assume(_collateralAmountToRedeem > 0);

        /*========================================================================*/
        /*================================ check healthFactor before redeeming ==============================*/

        uint256 healthFactorBefore = engine.getHealthFactor(chosenSender);
        vm.assume(healthFactorBefore >= 1e18);

        /*========================================================================*/
        /*================================ check healthFactor if redeeming being executed ==============================*/

        // first, get the whole information of the account
        (uint256 totalDscMintedOfSpecifiedMsgSender, uint256 totalCollateralValueOfSpecifiedMsgSender) =
            engine.getAccountInformation(chosenSender);

        // calculate the collateral that will be redeemed in usd
        uint256 collateralAmountToRedeemInUsd = engine.getUsdValue(collateralAddress, _collateralAmountToRedeem);

        // calculate the collateral value in usd if after the redeem is executed
        uint256 totalCollateralValueOfSpecifiedMsgSenderAfterRedeemed =
            totalCollateralValueOfSpecifiedMsgSender - collateralAmountToRedeemInUsd;

        // calculate the healthFactor if redeemed being executed
        uint256 healthFactorAfter = engine.calculateHealthfactor(
            totalDscMintedOfSpecifiedMsgSender, totalCollateralValueOfSpecifiedMsgSenderAfterRedeemed
        );
        vm.assume(healthFactorAfter >= 1e18);

        /*========================================================================*/
        /*================================ redeeming the collateral ==============================*/

        vm.startPrank(chosenSender);
        engine.redeemCollateral(collateralAddress, _collateralAmountToRedeem);
        vm.stopPrank();

        /*========================================================================*/
    }

    /**
     * ========================================================================
     **                           mintDscPathway()
     *?  minting dsc with specific requirement
     * @param _msgSenderSeed the sender that being chosen from already deposited user
     * @param _dscAmountToMint the amount of dsc to mint
     *========================================================================*
     */
    function mintDscPathway(uint256 _msgSenderSeed, uint256 _dscAmountToMint) public {
        /*================================ choosing a random deposited sender ==============================*/

        vm.assume(msgSender.length != 0);
        uint256 msgSenderIndex = _msgSenderSeed % msgSender.length;
        address chosenSender = msgSender[msgSenderIndex];

        /*========================================================================*/
        /*================================ check healthFactor before minting ==============================*/

        uint256 healthFactorBefore = engine.getHealthFactor(chosenSender);
        vm.assume(healthFactorBefore >= 1e18);

        /*========================================================================*/
        /*================================ check healthFactor if minting being executed ==============================*/
        
        // first, get the whole information of the account
        (uint256 totalDscMintedOfSpecifiedMsgSender, uint256 totalCollateralValueOfSpecifiedMsgSender) =
        engine.getAccountInformation(chosenSender);

        // set the max dsc that can be minted is collateral value divided by 2 (because 200% collateral)
        // minus totaldscminted, why cant we just went and about without these?
        // e.g.

        // collateralvalueinusd = 2000
        // minteddsc = 0.
        // meaning we can mint at maximum: 2000/2 - 0 = 1000

        // if collateralvalueinusd = 2000
        // minteddsc = 700
        // meaning we can mint at maximum: 2000/2 - 700 = 300

        // say i dont have these and just used assume dscminted > 0;
        // if collateralvalueinusd = 2000
        // minteddsc = 700
        // minting supposed to be 300 at max, but invariant will call a bigger number like type(uint256).max or smthng
        // then the totalMintOfSpecifiedMsgSenderAfterMinting will overflow
        uint256 maxDscMinted = (totalCollateralValueOfSpecifiedMsgSender / 2) - totalDscMintedOfSpecifiedMsgSender;
         _dscAmountToMint = bound(_dscAmountToMint, 0, maxDscMinted);
         vm.assume(_dscAmountToMint > 0);

        // calculate the total minted dsc if after the minting is executed
        uint256 totalMintOfSpecifiedMsgSenderAfterMinting = totalDscMintedOfSpecifiedMsgSender + _dscAmountToMint;
        // vm.assume(totalMintOfSpecifiedMsgSenderAfterMinting < type(uint256).max); // <== just safecheck for overflow, we dont need these checks bscuz if its overflows, it will revert and never hit these

        // calculate the healthFactor if minting executed
        uint256 healthFactorAfter = engine.calculateHealthfactor(
            totalMintOfSpecifiedMsgSenderAfterMinting, totalCollateralValueOfSpecifiedMsgSender
        );
        vm.assume(healthFactorAfter >= 1e18);
        
        /*========================================================================*/
        /*================================ redeeming the collateral ==============================*/
        
        vm.startPrank(chosenSender);
        engine.mintDsc(_dscAmountToMint);
        vm.stopPrank();
        totalCalled++;

        /*========================================================================*/
    }

    /**
     * ========================================================================
     **                           iThinkABetterliquidateV2Pathway()
     *?  liquidate anyone that have bad healthFactor
     * @param _msgSenderSeed the bad user that being chosen from already deposited user
     *
     * @notice not using the original cyfrin way of liquidating because of mentioned bug#2 (read the natspec of liqudiate() from DSCEngine.sol);
     * @notice bug#2 is never been proven by any function test, but by manual simulation;
     * 
     * @dev requirements for liquidation:
     * 1. user listed on address[] msgSender;
     * 2. user minted dsc and have debt
     * 3. price tank just enough for each listed address[] msgSender to be liquidated and have 10% bonus for reserve
     * 
     * @dev original workflow:
     * 1. choose a listed address[] msgSender; ✅
     * 2. make sure the user already minted on dsc by using vm.assume(totalDscMintedOfSpecifiedMsgSender > 0) or by calling mintDsc forcefully ✅
     * 3. get the account collateral value for weth and wbtc ✅
     * 4. make a liquidator (on constructor) deposit and mint a sufficient amount of dsc to burn (calculate it); ✅
     * 5. find out which collateral covers a bigger portion of the totalCollateralvalueInUsd ✅
     * 6. e.g if its wbtc, then we tank the wbtcUsdPriceFeed until the health factor went to 1e18 - 1 (enough for liquidation) <== hardest part
     * 7. check HealthFactor before ✅
     * 8. liquidate, record the liquidator weth and wbtc before and after amount, see if it fits the value of _amountDscToBurn + 10% of _amountDscToBurn (optional, i think) ✅
     * 9. check HealthFactor after ✅
     * 
     * @dev step 5th calculation workflow:
     * 1. find out which collateral covers the dominant value, if same, pick weth (e.g if its weth) ✅
     * 2. calculate the theValueInUsdNeededToBeRemovedForLiquidationToBeSuccessfull ✅
     * 3. if theValueInUsdNeededToBeRemovedForLiquidationToBeSuccessfull < wethValueInUsd => wethValueInUsd - theValueInUsdNeededToBeRemovedForLiquidationToBeSuccessfull = BadWethValue 
     *      ((uint256(price) * 1e10) * _collateralTokenAmount) / 1e18 = BadWethValue;
     *      (uint256(price) * 1e10) * _collateralTokenAmount = BadWethValue * 1e18;
     *      uint256(price) * 1e10 = (BadWethValue * 1e18) / _collateralTokenAmount;
     *      uint256(badPriceToGetBadWethvalue) = ((BadWethValue * 1e18) / _collateralTokenAmount) / 1e10; ==> calculation done ✅
     * 4. else if theValueInUsdNeededToBeRemovedForLiquidationToBeSuccessfull = wethValueInUsd  => price 0 ==> calculation done ✅
     * 5. else if theValueInUsdNeededToBeRemovedForLiquidationToBeSuccessfull > wethValueInUsd => theValueInUsdNeededToBeRemovedForLiquidationToBeSuccessfull -= wethValueInUsd
     *       price 0 ==> if(wethValueInUsd) wbtcValueInUsd - theValueInUsdNeededToBeRemovedForLiquidationToBeSuccessfull => did all the calculation again on step 3 ✅
     * 6. reset the mock price because other user that has debted could overflow (after original workflow step 9) ✅
     * 
     * ! Bug found
     * rule: redeeming collateral is impossible if the healthFactor is bad
     * liquidator liquidate only a partial quantity of DSC => health factor DOES improve, but the health factor still bad => impossible to redeem
     * e.g: 
     * dscMinted = 1010e18; totalCollateralValue = 2000e18; 
     * liquidator burned 10e18 dsc : dscMinted = 1010e18 - 10e18 = 1000e18;
     * liqudiator redeemed 10e18 of collateralValueInUsd + 10%, that makes it 11e18, so : 2000e18 - 11e18 = 1989e18;
     * 
     * so the value after liqduiating just 10e18 of dsc is:
     * dscMinted = 1000e18; totalCollateralValue = 1989e18; => hf still broken => redeeming impossible
     * 
     * ! unknown cause for bugs in invariant test:
     * at higher depth and runs, the health factor are not eligible for liquidation
     *========================================================================*
     */
function iThinkABetterliquidateV2Pathway(uint256 _msgSenderSeed /*, uint256 _amountDscToBurn */ ) public { //! _amountDscToBurn is not needed in V3
        /*================================ choosing a random deposited sender ==============================*/

        vm.assume(msgSender.length != 0);
        uint256 msgSenderIndex = _msgSenderSeed % msgSender.length;
        address chosenSender = msgSender[msgSenderIndex];

        /*========================================================================*/
        /*================================ making sure the debtor had debt (minted dsc) ==============================*/
        
        (uint256 totalDscMintedOfSpecifiedMsgSender, uint256 totalCollateralValueOfSpecifiedMsgSender) = engine.getAccountInformation(chosenSender);
        vm.assume(totalDscMintedOfSpecifiedMsgSender > 0);
        
        // uint256 amountDscToBurn = bound(_amountDscToBurn, 0, totalDscMintedOfSpecifiedMsgSender);//! not needed in V3
        // vm.assume(amountDscToBurn > 0); //! not needed in V3

        /*========================================================================*/
        /*================================ get the account collateral value of weth and wbtc ==============================*/
        
        uint256 collateralValueOfWethOfSpecifiedMsgSender = engine.getAccountCollateralValueForSpecificCollateral(chosenSender, weth);
        uint256 collateralValueOfWbtcOfSpecifiedMsgSender = engine.getAccountCollateralValueForSpecificCollateral(chosenSender, wbtc);

        uint256 collateralAmountOfWethOfSpecifiedMsgSender = engine.getAccountCollateralAmountForSpecificCollateral(chosenSender, weth);
        uint256 collateralAmountOfWbtcOfSpecifiedMsgSender = engine.getAccountCollateralAmountForSpecificCollateral(chosenSender, wbtc);

        /*========================================================================*/
        /*================================ give the liqudiator dsc and approve the transfer ==============================*/

        // uint256 amountOfWethToSpend = engine.getTokenAmountFromUsd(weth, totalCollateralValueOfSpecifiedMsgSender);
        vm.startPrank(liquidator);
        wethCon.mint(liquidator, (collateralAmountOfWethOfSpecifiedMsgSender + collateralAmountOfWbtcOfSpecifiedMsgSender) * 2);
        wethCon.approve(address(engine), (collateralAmountOfWethOfSpecifiedMsgSender + collateralAmountOfWbtcOfSpecifiedMsgSender) * 2);
        engine.depositCollateral(weth, (collateralAmountOfWethOfSpecifiedMsgSender + collateralAmountOfWbtcOfSpecifiedMsgSender) * 2);
        engine.mintDsc(totalDscMintedOfSpecifiedMsgSender * 2);
        vm.stopPrank();
        
        /*========================================================================*/
        /*================================ determined which collateral cover the dominant portfolio, if its the same, pick weth ==============================*/
        
        // this one is comparing the collateral usd value
        address collateralToTankThePrice;
        uint256 theChosenCollateralValueInUsd;
        uint256 theChosenCollateralAmount;
        if(collateralValueOfWethOfSpecifiedMsgSender >= collateralValueOfWbtcOfSpecifiedMsgSender) {
            collateralToTankThePrice = wethUsdPriceFeed;
            theChosenCollateralValueInUsd = collateralValueOfWethOfSpecifiedMsgSender;
            theChosenCollateralAmount = collateralAmountOfWethOfSpecifiedMsgSender;
        } else {
            collateralToTankThePrice = wbtcUsdPriceFeed;
            theChosenCollateralValueInUsd = collateralValueOfWbtcOfSpecifiedMsgSender;
            theChosenCollateralAmount = collateralAmountOfWbtcOfSpecifiedMsgSender;
        }

        // this one is comparing the collateral amount
        // address collateralToTankThePrice;
        // uint256 theChosenCollateralValueInUsd;
        // uint256 theChosenCollateralAmount;
        // if(collateralAmountOfWethOfSpecifiedMsgSender >= collateralAmountOfWbtcOfSpecifiedMsgSender) {
        //     collateralToTankThePrice = wethUsdPriceFeed;
        //     theChosenCollateralValueInUsd = collateralValueOfWethOfSpecifiedMsgSender;
        //     theChosenCollateralAmount = collateralAmountOfWethOfSpecifiedMsgSender;
        // } else {
        //     collateralToTankThePrice = wbtcUsdPriceFeed;
        //     theChosenCollateralValueInUsd = collateralValueOfWbtcOfSpecifiedMsgSender;
        //     theChosenCollateralAmount = collateralAmountOfWbtcOfSpecifiedMsgSender;
        // }

        /*========================================================================*/
        /*================================ calculate and tank the price of the collateral ==============================*/
        address sender = chosenSender; //! stack too deep solution        
        
        //? Don't worry about the math below
        // ((totalCollateralValueOfSpecifiedMsgSender / 2) * 1e18)/ totalDscMintedOfSpecifiedMsgSender = 1e18
        // ((2000e18 / 2) * 1e18) / 1000e18 = 1e18
        // ((2000e18 / 2) * 1e18) = 1000e18 * 1e18

        // ((totalCollateralValueOfSpecifiedMsgSender / 2) * 1e18)/ totalDscMintedOfSpecifiedMsgSender = (1e18 - 1)
        // ((2000e18 / 2) * 1e18) / 1000e18 = (1e18 - 1)
        // ((2000e18 / 2) * 1e18) = 1000e18 * (1e18 - 1)
        // (2000e18 / 2) = (1000e18 * (1e18 - 1)) / 1e18
        // 2000e18 = (1000e18 * (1e18 - 1)) * 2 / 1e18
        
        // totalCollateralValueOfSpecifiedMsgSender = (totalDscMintedOfSpecifiedMsgSender * (1e18 - 1)) * 2 / 1e18
        uint256 totalCollateralValueNeededForLiquidationToHappened = (totalDscMintedOfSpecifiedMsgSender * (1e18 - 1)) * 2 / 1e18;
        uint256 theValueInUsdNeededToBeRemovedForLiquidationToBeSuccessfull = totalCollateralValueOfSpecifiedMsgSender - totalCollateralValueNeededForLiquidationToHappened;
        
        uint256 BadCollateralvalueInUsd = 0;
        int256 badPrice = 0;
        if(theValueInUsdNeededToBeRemovedForLiquidationToBeSuccessfull < theChosenCollateralValueInUsd) {
            BadCollateralvalueInUsd = theChosenCollateralValueInUsd - theValueInUsdNeededToBeRemovedForLiquidationToBeSuccessfull;
            badPrice = _calculatePriceNeededToMakeABadPrice(BadCollateralvalueInUsd, theChosenCollateralAmount);
            _updateMockAnswers(collateralToTankThePrice, badPrice);
        } else if (theValueInUsdNeededToBeRemovedForLiquidationToBeSuccessfull == theChosenCollateralValueInUsd) {
            _updateMockAnswers(collateralToTankThePrice, 0);
        } else if (theValueInUsdNeededToBeRemovedForLiquidationToBeSuccessfull > theChosenCollateralValueInUsd) {
            theValueInUsdNeededToBeRemovedForLiquidationToBeSuccessfull -= theChosenCollateralValueInUsd;
            _updateMockAnswers(collateralToTankThePrice, 0);
            if(theChosenCollateralValueInUsd == collateralValueOfWethOfSpecifiedMsgSender) {
                BadCollateralvalueInUsd = collateralValueOfWbtcOfSpecifiedMsgSender - theValueInUsdNeededToBeRemovedForLiquidationToBeSuccessfull;
                badPrice = _calculatePriceNeededToMakeABadPrice(BadCollateralvalueInUsd, collateralAmountOfWbtcOfSpecifiedMsgSender);
                _updateMockAnswers(wbtcUsdPriceFeed, badPrice);
            }
        }
        
        /*========================================================================*/
        /*================================ liquidate (finally) ==============================*/
        vm.startPrank(liquidator);
        dsc.approve(address(engine), type(uint256).max);
        vm.stopPrank();

        // uint256 dscToBurn = amountDscToBurn; //! stack too deep solution // not needed in V3
        healthFactorBeforeLiquidate = engine.getHealthFactor(sender);
        vm.startPrank(liquidator);
        // engine.iThinkABetterliquidateV2(sender, dscToBurn); //! bug right here, we cannot randomly burn dsc, we must burn all of them to get good hf, otherwise it the collateral cannot be redeemed
        engine.iThinkABetterliquidateV3(sender);
        vm.stopPrank();
        healthFactorAfterLiquidate = engine.getHealthFactor(sender);
        
        /*========================================================================*/
        /*================================ reset the mock price to avoid disturbing others users healthFactor==============================*/
        
        _resetMockPrice();
        
        /*========================================================================*/

    }

    function _calculatePriceNeededToMakeABadPrice(uint256 _badCollateralvalue, uint256 _collateralTokenAmount) private pure returns (int256){
        uint256 badPriceToGetBadWethvalue  = ((_badCollateralvalue * 1e18) / _collateralTokenAmount) / 1e10;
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

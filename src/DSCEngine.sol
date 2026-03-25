// SPDX-License-Identifier: MIT

// Inside each contract, library or interface, use the following order:
// Type declarations
// State variables
// Events
// Errors
// Modifiers
// Functions

// Functions should be grouped according to their visibility and ordered:
// constructor
// receive function (if exists)
// fallback function (if exists)
// external
// public
// internal
// private
// external & public view pure

pragma solidity 0.8.19;

import {AggregatorV3Interface} from "@chainlink/contracts/src/v0.8/interfaces/AggregatorV3Interface.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/security/ReentrancyGuard.sol";
import {DecentralizedStableCoin} from "./DecentralizedStableCoin.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {OracleLib} from "./libraries/OracleLib.sol";

/**
 * =======================================================================================================================
 *                                                      ABOUT
 * @title          : DSCEngine
 * @author         : ALtera21
 * @notice         : Designed to be as minimal as possible, and have the tokens maintain a 1 token = $1 peg.
 * @notice         : Similar to DAI, if DAI had no governanc, no fees, and backed by wETH and wBTC
 * @notice         : This contract is the core of the DSC system. It handles all the logic for minting and redeeming DSC, as well as depositing & withdrawing collateral.
 * @notice         : this contract is bery loosely based on the MakerDAO DSS (DAI) system
 * @notice         : Our DSC system should always be "overcollateralized". AT no point
 *=======================================================================================================================*
 */

contract DSCEngine is ReentrancyGuard {
    /**
     * ================================================================================================
     *                                         MODIFIERS
     *================================================================================================*
     */
    using OracleLib for AggregatorV3Interface;

    /**
     * ================================================================================================
     *                                         STATE VARIABLES
     *================================================================================================*
     */
    DecentralizedStableCoin private immutable I_DSC;
    mapping(address user => mapping(address collateralAddress => uint256 collateralAmount)) private
        sCollateralDeposited; //not in usd
    mapping(address collateralAddress => address priceFeed) private sPriceFeeds;
    mapping(address user => uint256 amountDscMinted) private sDscMinted;
    uint256 private constant ADDITIONAL_FEED_PRECISION = 1e10;
    uint256 private constant LIQUIDATION_PRECISION = 100;
    uint256 private constant LIQUIDATION_THRESHOLD = 50;
    uint256 private constant MIN_HEALTH_FACTOR = 1e18;
    uint256 private constant LIQUIDATION_BONUS = 10; // a 10% bonus
    uint256 private constant PRECISION = 1e18;
    address[] private sCollateralTokens;

    /**
     * ================================================================================================
     *                                         EVENTS
     *================================================================================================*
     */

    event CollateralDeposited(
        address indexed user, address indexed tokenCollateralAddress, uint256 indexed collateralAmount
    );
    event CollateralRedeemed(
        address indexed from, address indexed to, address indexed tokenCollateralAddress, uint256 redeemedAmount
    );
    event DSCBurned(address indexed user, uint256 amountDscToMint);

    /**
     * ================================================================================================
     *                                         ERRORS
     *================================================================================================*
     */

    error DSCEngine__CollateralAddressesAndPriceFeedAddressesMustBeSameLength();
    error DSCEngine__BreaksHealthFactor(uint256 healthFactor);
    error DSCEngine__HealthFactorOk(uint256 healthFactor);
    error DSCEngine__TokenCollateralNotAllowed();
    error DSCEngine__HealthFactorNotImproved();
    error DSCEngine__NeedsMoreThanZero();
    error DSCEngine__TransferFailed();
    error DSCEngine__MintFailed();

    /**
     * ================================================================================================
     *                                         MODIFIERS
     *================================================================================================*
     */

    modifier moreThanZero(uint256 _amount) {
        _moreThanZero(_amount);
        _;
    }

    modifier isAllowedToken(address _tokenCollateralAddress) {
        _isAllowedToken(_tokenCollateralAddress);
        _;
    }
    /**
     * ================================================================================================
     *                                         FUNCTIONS
     *================================================================================================*
     */

    constructor(address[] memory _collatralAddresses, address[] memory _priceFeedAddresses, address _dscAddress) {
        if (
            (_collatralAddresses.length != _priceFeedAddresses.length) || (_collatralAddresses.length == 0)
                || (_dscAddress == address(0))
        ) {
            // if (_collatralAddresses.length != _priceFeedAddresses.length) {
            revert DSCEngine__CollateralAddressesAndPriceFeedAddressesMustBeSameLength();
        }
        for (uint256 i = 0; i < _collatralAddresses.length; i++) {
            sPriceFeeds[_collatralAddresses[i]] = _priceFeedAddresses[i];
            sCollateralTokens.push(_collatralAddresses[i]);
        }

        I_DSC = DecentralizedStableCoin(_dscAddress);
    }

    /**
     * ------------------------------------------------------------------------
     *                           EXTERNAL FUNCTIONS
     *------------------------------------------------------------------------*
     */

    /**
     * ========================================================================
     **              depostiCollateralAndMintDsc()
     *?  Allows user to deposit their collateral in wETH or wBTC and mint DSC
     * @param _tokenCollateralAddress The address of the token to deposit as collateral
     * @param _collateralAmount The amount of collateral to deposit
     * @param _amountDscToMint The amount of DSC to mint
     *========================================================================*
     */
    function depostiCollateralAndMintDsc(
        address _tokenCollateralAddress,
        uint256 _collateralAmount,
        uint256 _amountDscToMint
    ) external {
        depositCollateral(_tokenCollateralAddress, _collateralAmount);
        mintDsc(_amountDscToMint);
    }

    /**
     * ========================================================================
     **              depositCollateral()
     *?  Allows user to deposit their collateral in wETH or wBTC
     * @param _tokenCollateralAddress The address of the token to deposit as collateral
     * @param _collateralAmount The amount of collateral to deposit
     *========================================================================*
     */

    function depositCollateral(address _tokenCollateralAddress, uint256 _collateralAmount)
        public
        moreThanZero(_collateralAmount)
        isAllowedToken(_tokenCollateralAddress)
        nonReentrant
    {
        sCollateralDeposited[msg.sender][_tokenCollateralAddress] += _collateralAmount;
        emit CollateralDeposited(msg.sender, _tokenCollateralAddress, _collateralAmount);
        bool success = IERC20(_tokenCollateralAddress).transferFrom(msg.sender, address(this), _collateralAmount);
        if (!success) revert DSCEngine__TransferFailed();
    }

    function redeemCollateral(address _tokenCollateralAddress, uint256 _collateralAmountToRedeem)
        public
        moreThanZero(_collateralAmountToRedeem)
        nonReentrant
    {
        _redeemCollateralFrom(msg.sender, _tokenCollateralAddress, _collateralAmountToRedeem);
    }

    /**
     * ========================================================================
     **              redeemCollateralForDsc()
     *?  Allows user to redeem and burn DSC
     * @param _tokenCollateralAddress The collateral that will be redeemed
     * @param _collateralAmountToRedeem The amount of collateral to be redeemed
     * @param _amountDscToBurn The amount of DSC to be burned
     *========================================================================*
     */
    function redeemCollateralForDsc(
        address _tokenCollateralAddress,
        uint256 _collateralAmountToRedeem,
        uint256 _amountDscToBurn
    ) external {
        burnDsc(_amountDscToBurn);
        redeemCollateral(_tokenCollateralAddress, _collateralAmountToRedeem);
    }

    /**
     * ========================================================================
     **              mintDsc()
     *?  Allows user to mint their DSC
     * @param _amountDscToMint The amount of DSC to mint
     * @notice They must have more collateral value than the minimum threshold
     *========================================================================*
     */
    function mintDsc(uint256 _amountDscToMint) public moreThanZero(_amountDscToMint) nonReentrant {
        sDscMinted[msg.sender] += _amountDscToMint;
        _revertIfHealthFactorIsBroken(msg.sender);
        bool minted = I_DSC.mint(msg.sender, _amountDscToMint);
        if (!minted) revert DSCEngine__MintFailed();
    }

    function burnDsc(uint256 _amountDscToBurn) public moreThanZero(_amountDscToBurn) nonReentrant {
        _burnDscFrom(msg.sender, _amountDscToBurn);
    }

    /**
     * ========================================================================
     **              liquidate()
     *?  Allows others to liquidate a bad position
     * @param _tokenCollateralAddress the address of the collateral that wanted to be redeemed
     * @param _user The user who has broken the health factor
     * @param _amountDscToBurn The amount of DSC you want to burn to improve the users health factors
     *
     * @notice you can partially liquidate a user.
     * @notice you will get a liquidation bonus for taking the users funds
     * @notice This function working assumes the protocol will beroughly 200% overcollateralized in order for this to work.
     * @notice known bug#1 : if the protocol were 100% + 10% liquidation bonus or less collateralized, then we wouldn't be able to incentivized the liquidators
     * @notice known bug#2 : if most users just liquidate everything into weth, so the contract has no more weth to liquidate. and everyone weth is gone leaving only wbtc
     *
     * @notice feature to liquidate in the event the protocol is insolvent, and sweep extra amounts into a treasury
     *========================================================================*
     */
    function liquidate(address _tokenCollateralAddress, address _user, uint256 _amountDscToBurn)
        external
        moreThanZero(_amountDscToBurn)
        nonReentrant
    {
        uint256 startingUserHealthFactor = _healthFactor(_user); // bad user == 2000e18 and 1500e18 dsc == hf = 2/3 * 1e18
        if (startingUserHealthFactor >= MIN_HEALTH_FACTOR) revert DSCEngine__HealthFactorOk(startingUserHealthFactor);
        uint256 tokenAmountFromDebtCovered = getTokenAmountFromUsd(_tokenCollateralAddress, _amountDscToBurn);
        uint256 bonusCollateral = (tokenAmountFromDebtCovered * LIQUIDATION_BONUS) / LIQUIDATION_PRECISION;
        uint256 totalCollateralToRedeem = tokenAmountFromDebtCovered + bonusCollateral;
        _burnDscFrom(_user, _amountDscToBurn);
        _redeemCollateralFrom(_user, _tokenCollateralAddress, totalCollateralToRedeem);
        uint256 endingUserHealthFactor = _healthFactor(_user);
        if (endingUserHealthFactor <= startingUserHealthFactor) revert DSCEngine__HealthFactorNotImproved();
    }

    /**
     * ========================================================================
     **              iThinkABetterliquidateV1()
     *?  Allows others to liquidate a bad position
     * @param _user The user who has broken the health factor
     * @param _amountDscToBurn The amount of DSC you want to burn to improve the users health factors
     *
     * @notice purpose is the same as liquidate().
     * @notice uses selfmade getAccountCollateralValueForEachAndEveryCollateral() function
     * @notice known bug#2 : gone
     * @notice needs improvement, i expect these to burn tons of gas
     *========================================================================*
     */
    function iThinkABetterliquidateV1(address _user, uint256 _amountDscToBurn)
        external
        moreThanZero(_amountDscToBurn)
        nonReentrant
    {
        uint256 startingUserHealthFactor = _healthFactor(_user);
        if (startingUserHealthFactor >= MIN_HEALTH_FACTOR) revert DSCEngine__HealthFactorOk(startingUserHealthFactor);
        uint256[] memory everyCollateralValueInUsd = getAccountCollateralValueForEachAndEveryCollateral(_user); // 1st scene: weth=1200e18 wbtc=800e18 debt=1500e18 // 2nd scene: weth=1600e18 wbtc=100e18 debt=1500e18 // 3rd scene: weth=1500e18 wbtc=200e18 debt=1500e18
        _burnDscFrom(_user, _amountDscToBurn);

        uint256 collateralTokensLength = sCollateralTokens.length;
        uint256 totalDebtRedeemed = _amountDscToBurn; // 1500e18
        uint256 bonusRedeemed = totalDebtRedeemed * LIQUIDATION_BONUS / LIQUIDATION_PRECISION; // bonus = 150e18

        for (uint256 i = 0; i < collateralTokensLength; i++) {
            if (everyCollateralValueInUsd[i] <= totalDebtRedeemed) {
                // 1st scene: weth=1200e18 totalDebtRedeemed=1500e18 => second loop wbtc=800e18 totalDebtRedeemed=300e18
            // 2nd scene: weth=1600e18 totalDebtRedeemed=1500e18 => to else
                // 3rd scene: weth=1500e18 totalDebtRedeemed=1500e18

                if (totalDebtRedeemed == 0) continue;
                if (everyCollateralValueInUsd[i] == 0) continue;
                uint256 tokenCollateralAmount =
                    getTokenAmountFromUsd(sCollateralTokens[i], everyCollateralValueInUsd[i]);
                _redeemCollateralFrom(_user, sCollateralTokens[i], tokenCollateralAmount);
                totalDebtRedeemed -= everyCollateralValueInUsd[i]; // 1st scene: 1500e18 - 1200e18 == 300e18 // 3rd scene: 1500e18 - 1500e18 == 0
            } else {
                if (totalDebtRedeemed == 0) continue;
                uint256 tokenCollateralAmount = getTokenAmountFromUsd(sCollateralTokens[i], totalDebtRedeemed);
                _redeemCollateralFrom(_user, sCollateralTokens[i], tokenCollateralAmount); // 1st scene: wbtc - totalDebtRedeemed 800e18 - 300e18 = 500e18
                // 2nd scene: weth - totalDebtRedeemed 1600e18 - 1500e18 = 100e18
                totalDebtRedeemed = 0;
            }

            // for redeeming bonus
            if (everyCollateralValueInUsd[i] <= bonusRedeemed) {
                // 1st scene: weth=0 bonusRedeemed=150e18 => second loop wbtc=500e18 bonusRedeemed=150e18
            // 2nd scene: weth=100e18 bonusRedeemed=150e18 => second loop wbtc 100e18 bonusRedeemed=50e18
                // 3rd scene: weth=0 bonusRedeemed=150e18 => second loop wbtc=200e18 bonusRedeemed=150e18
                if (bonusRedeemed == 0) continue;
                if (everyCollateralValueInUsd[i] == 0) continue;
                uint256 tokenCollateralAmount =
                    getTokenAmountFromUsd(sCollateralTokens[i], everyCollateralValueInUsd[i]);
                _redeemCollateralFrom(_user, sCollateralTokens[i], tokenCollateralAmount);
                bonusRedeemed -= everyCollateralValueInUsd[i]; // 2nd scene: 150e18 - 100e18 = 50e18
            } else {
                if (bonusRedeemed == 0) continue;
                uint256 tokenCollateralAmount = getTokenAmountFromUsd(sCollateralTokens[i], bonusRedeemed);
                _redeemCollateralFrom(_user, sCollateralTokens[i], tokenCollateralAmount);
                bonusRedeemed = 0;
            }
        }

        uint256 endingUserHealthFactor = _healthFactor(_user);
        if (endingUserHealthFactor <= startingUserHealthFactor) revert DSCEngine__HealthFactorNotImproved(); //do we even need starting and ending health factor?
        _revertIfHealthFactorIsBroken(_user);
    }

    /**
     * ========================================================================
     **              iThinkABetterliquidateV2()
     *?  Allows others to liquidate a bad position
     * @param _user The user who has broken the health factor
     * @param _amountDscToBurn The amount of DSC you want to burn to improve the users health factors
     *
     * @notice better gas consumtion than iThinkABetterliquidateV1()
     *========================================================================*
     */
    function iThinkABetterliquidateV2(address _user, uint256 _amountDscToBurn)
        external
        moreThanZero(_amountDscToBurn)
        nonReentrant
    {
        uint256 startingUserHealthFactor = _healthFactor(_user);
        if (startingUserHealthFactor >= MIN_HEALTH_FACTOR) revert DSCEngine__HealthFactorOk(startingUserHealthFactor);
        uint256[] memory everyCollateralValueInUsd = getAccountCollateralValueForEachAndEveryCollateral(_user);
        _burnDscFrom(_user, _amountDscToBurn);

        uint256 collateralTokensLength = sCollateralTokens.length;
        uint256 totalDebtRedeemed = _amountDscToBurn;
        uint256 bonusRedeemed = totalDebtRedeemed * LIQUIDATION_BONUS / LIQUIDATION_PRECISION;
        uint256 totalRedeemed = totalDebtRedeemed + bonusRedeemed;

        for (uint256 i = 0; i < collateralTokensLength; i++) {
            if (everyCollateralValueInUsd[i] <= totalRedeemed) {
                if (totalRedeemed == 0) return;
                if (everyCollateralValueInUsd[i] == 0) return;
                uint256 tokenCollateralAmount =
                    getTokenAmountFromUsd(sCollateralTokens[i], everyCollateralValueInUsd[i]);
                _redeemCollateralFrom(_user, sCollateralTokens[i], tokenCollateralAmount);
                totalRedeemed -= everyCollateralValueInUsd[i];
            } else {
                if (totalRedeemed == 0) return;
                uint256 tokenCollateralAmount = getTokenAmountFromUsd(sCollateralTokens[i], totalRedeemed);
                _redeemCollateralFrom(_user, sCollateralTokens[i], tokenCollateralAmount);
                totalRedeemed = 0;
            }
        }

        uint256 endingUserHealthFactor = _healthFactor(_user);
        if (endingUserHealthFactor <= startingUserHealthFactor) revert DSCEngine__HealthFactorNotImproved(); //do we even need starting and ending health factor? will this revert even hit?
    }

    /**
     * ========================================================================
     **              iThinkABetterliquidateV3()
     *?  Allows others to liquidate a bad position
     * @param _user The user who has broken the health factor
     *
     * @notice a bug has been found when fuzz testing with iThinkABetterliquidateV2()
     * @notice more info of the bug can be read in HandlerRemake.t.sol::HandlerRemake on iThinkABetterliquidateV2Pathway() function's natspec
     * @notice this function fix the bugs by adding a getDscMinted()
     * @notice this forces the liqudiator to pay all of the bad user's debt
     * @notice known bug#3 : if the one in debt is a whale, the debt will be too big for anyone in the system to pay
     *========================================================================*
     */
    function iThinkABetterliquidateV3(address _user)
        external
        nonReentrant
    {
        uint256 amountDscToBurn = getDscMinted(_user);
        uint256 startingUserHealthFactor = _healthFactor(_user);
        if (startingUserHealthFactor >= MIN_HEALTH_FACTOR) revert DSCEngine__HealthFactorOk(startingUserHealthFactor);
        uint256[] memory everyCollateralValueInUsd = getAccountCollateralValueForEachAndEveryCollateral(_user);
        _burnDscFrom(_user, amountDscToBurn);

        uint256 collateralTokensLength = sCollateralTokens.length;
        uint256 totalDebtRedeemed = amountDscToBurn;
        uint256 bonusRedeemed = totalDebtRedeemed * LIQUIDATION_BONUS / LIQUIDATION_PRECISION;
        uint256 totalRedeemed = totalDebtRedeemed + bonusRedeemed;

        for (uint256 i = 0; i < collateralTokensLength; i++) {
            if (everyCollateralValueInUsd[i] <= totalRedeemed) {
                if (totalRedeemed == 0) return;
                if (everyCollateralValueInUsd[i] == 0) return;
                uint256 tokenCollateralAmount =
                    getTokenAmountFromUsd(sCollateralTokens[i], everyCollateralValueInUsd[i]);
                _redeemCollateralFrom(_user, sCollateralTokens[i], tokenCollateralAmount);
                totalRedeemed -= everyCollateralValueInUsd[i];
            } else {
                if (totalRedeemed == 0) return;
                uint256 tokenCollateralAmount = getTokenAmountFromUsd(sCollateralTokens[i], totalRedeemed);
                _redeemCollateralFrom(_user, sCollateralTokens[i], tokenCollateralAmount);
                totalRedeemed = 0;
            }
        }
    }

    /**
     * ------------------------------------------------------------------------
     *                           INTERNAL FUNCTIONS
     *------------------------------------------------------------------------*
     */

    function _revertIfHealthFactorIsBroken(address _user) internal view {
        uint256 userHealthFactor = _healthFactor(_user);
        if (userHealthFactor < MIN_HEALTH_FACTOR) revert DSCEngine__BreaksHealthFactor(userHealthFactor);
    }

    /**
     * ------------------------------------------------------------------------
     *                           PRIVATE FUNCTIONS
     *------------------------------------------------------------------------*
     */

    /**
     * @dev do not call _burnDscFrom() and _redeemCollateralFrom() unless the function calling it is checking for health factor
     */
    // selfmade function
    function _burnDscFrom(address _from, uint256 _amountDscToBurn) private {
        sDscMinted[_from] -= _amountDscToBurn;
        emit DSCBurned(_from, _amountDscToBurn);
        bool success = I_DSC.transferFrom(msg.sender, address(this), _amountDscToBurn);
        if (!success) revert DSCEngine__TransferFailed();
        I_DSC.burn(_amountDscToBurn);
    }

    // selfmade function
    function _redeemCollateralFrom(address _from, address _tokenCollateralAddress, uint256 _collateralAmountToRedeem)
        private
    {
        sCollateralDeposited[_from][_tokenCollateralAddress] -= _collateralAmountToRedeem;
        emit CollateralRedeemed(_from, msg.sender, _tokenCollateralAddress, _collateralAmountToRedeem);
        _revertIfHealthFactorIsBroken(_from);
        bool success = IERC20(_tokenCollateralAddress).transfer(msg.sender, _collateralAmountToRedeem);
        if (!success) revert DSCEngine__TransferFailed();
    }

    /**
     * ========================================================================
     **              _healthFactor()
     *?  Returns how close to liquidation a user is. if a user goes below 1(1e18), then they get liquidated
     *========================================================================*
     */
    function _healthFactor(address _user) private view returns (uint256) {
        (uint256 totalDscMinted, uint256 collateralValueInUsd) = _getAccountInformation(_user);
        return _calculateHealthfactor(totalDscMinted, collateralValueInUsd);
    }

    function _calculateHealthfactor(uint256 _totalDscMinted, uint256 _collateralValueInUsd)
        private
        pure
        returns (uint256)
    {
        if (_totalDscMinted <= 0) return type(uint256).max;
        uint256 collateralAdjustedForThreshold = (_collateralValueInUsd * LIQUIDATION_THRESHOLD) / LIQUIDATION_PRECISION;
        return collateralAdjustedForThreshold * PRECISION / _totalDscMinted;
    }

    // function _betterHealthFactor(address _user) private view returns(uint256) {
    //     (uint256 totalDscMinted, uint256 collateralValueInUsd) = _getAccountInformation(_user);
    //     if(totalDscMinted <= 0) return type(uint256).max;
    //     uint256 collateralAdjustedForThreshold = (collateralValueInUsd * LIQUIDATION_THRESHOLD) / LIQUIDATION_PRECISION;
    //     uint256 dscMintedAdjustedForLiquidationBonus = totalDscMinted + (totalDscMinted * 10 / 100);
    //     return collateralAdjustedForThreshold * PRECISION / dscMintedAdjustedForLiquidationBonus;
    // }

    function _getAccountInformation(address _user)
        private
        view
        returns (uint256 totalDscMinted, uint256 collateralValueInUsd)
    {
        totalDscMinted = sDscMinted[_user];
        collateralValueInUsd = getAccountCollateralValue(_user);
    }

    function _moreThanZero(uint256 _amount) private pure {
        if (_amount == 0) revert DSCEngine__NeedsMoreThanZero();
    }

    function _isAllowedToken(address _collateralAddress) private view {
        if (sPriceFeeds[_collateralAddress] == address(0)) {
            revert DSCEngine__TokenCollateralNotAllowed();
        }
    }

    /**
     * ------------------------------------------------------------------------
     *                           EXTERNAL & PUBLIC VIEW FUNCTIONS
     *------------------------------------------------------------------------*
     */

    function getAccountCollateralValue(address _user) public view returns (uint256) {
        uint256 collateralTokensLength = sCollateralTokens.length;
        uint256 totalCollateralValueInUsd;
        for (uint256 i = 0; i < collateralTokensLength; i++) {
            address tokenCollateralAddress = sCollateralTokens[i];
            uint256 collateralAmount = sCollateralDeposited[_user][tokenCollateralAddress];
            totalCollateralValueInUsd += getUsdValue(tokenCollateralAddress, collateralAmount);
        }
        return totalCollateralValueInUsd;
    }

    // selfmade function
    function getAccountCollateralValueForSpecificCollateral(address _user, address _tokenCollateralAddress)
        public
        view
        returns (uint256)
    {
        uint256 collateralAmount = sCollateralDeposited[_user][_tokenCollateralAddress];
        return getUsdValue(_tokenCollateralAddress, collateralAmount);
    }

    // selfmade function
    function getAccountCollateralValueForEachAndEveryCollateral(address _user) public view returns (uint256[] memory) {
        uint256 collateralTokensLength = sCollateralTokens.length;
        uint256[] memory collateral = new uint256[](collateralTokensLength); // <== claude suggest to size these properly so i add `new uint256[](collateralTokensLength)`
        for (uint256 i = 0; i < collateralTokensLength; i++) {
            address tokenCollateralAddress = sCollateralTokens[i];
            collateral[i] = getAccountCollateralValueForSpecificCollateral(_user, tokenCollateralAddress);
        }
        return collateral;
    }

    //selfmade function
    function getAccountCollateralAmountForSpecificCollateral(address _user, address _tokenCollateralAddress)
        public
        view
        returns (uint256)
    {
        return sCollateralDeposited[_user][_tokenCollateralAddress];
    }

    function getUsdValue(address _collateralTokenAddress, uint256 _collateralTokenAmount)
        public
        view
        returns (uint256)
    {
        (, int256 price,,,) = AggregatorV3Interface(sPriceFeeds[_collateralTokenAddress]).staleChecker();
        return ((uint256(price) * ADDITIONAL_FEED_PRECISION * _collateralTokenAmount) / PRECISION);
    }

    function getTokenAmountFromUsd(address _tokenCollateralAddress, uint256 _collateralAmountInUsd)
        public
        view
        returns (uint256)
    {
        (, int256 price,,,) = AggregatorV3Interface(sPriceFeeds[_tokenCollateralAddress]).staleChecker();
        return (_collateralAmountInUsd * PRECISION / (uint256(price) * ADDITIONAL_FEED_PRECISION));
    } // 1500e18 * 1e18 / 2000e18 == 3/4 * 1e18 == 0.75 eth

    function getHealthFactor(address _user) external view returns (uint256) {
        return _healthFactor(_user);
    }

    function calculateHealthfactor(uint256 _totalDscMinted, uint256 _collateralValueInUsd)
        external
        pure
        returns (uint256)
    {
        return _calculateHealthfactor(_totalDscMinted, _collateralValueInUsd);
    }

    function getAccountInformation(address _user)
        external
        view
        returns (uint256 totalDscMinted, uint256 collateralValueInUsd)
    {
        (totalDscMinted, collateralValueInUsd) = _getAccountInformation(_user);
    }

    function getCollateralAddress(uint256 _sCollateralTokensIndex) public view returns(address){
        return sCollateralTokens[_sCollateralTokensIndex];
    }

    function getDscMinted(address _user) public view returns(uint256) {
        return sDscMinted[_user];
    }
}

// SPDX-License-Identifier: MIT
pragma solidity 0.8.19;

import {AggregatorV3Interface} from "@chainlink/contracts/src/v0.8/interfaces/AggregatorV3Interface.sol";

/**
 * =======================================================================================================================
 *                                                      ABOUT
 * @title          : DSCEngine
 * @author         : ALtera21
 * @notice         : This library is used to checked the chainlink oracle for stale data.
 * @notice         : If a price is stale, the function will revert and render the DSCEngine unusable - this is by design
 *=======================================================================================================================*
 */

library OracleLib {
    error OracleLib__StalePrice();

    uint256 private constant TIMEOUT = 3 hours;

    function staleChecker(AggregatorV3Interface priceFeed)
        public
        view
        returns (uint80, int256, uint256, uint256, uint80)
    {
        (uint80 roundId, int256 answer, uint256 startedAt, uint256 updatedAt, uint80 answeredInRound) = priceFeed.latestRoundData();

        uint256 secondSince = block.timestamp - updatedAt;
        if(secondSince > TIMEOUT) revert OracleLib__StalePrice();
        return (roundId, answer, startedAt, updatedAt, answeredInRound);
    }
}

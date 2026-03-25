// SPDX-License-Identifier: MIT
pragma solidity 0.8.19;

import {Script} from "forge-std/Script.sol";
import {MockV3Aggregator} from "../test/mocks/MockV3Aggregator.sol";
import {ERC20Mock} from "../test/mocks/ERC20Mock.sol";

contract HelperConfig is Script {

    struct NetworkConfig {
        address wethUsdPriceFeed;
        address wbtcUsdPriceFeed;
        address weth;
        address wbtc;
        address deployerAddress;
    }

    NetworkConfig public activeNetworkConfig;

    constructor() {
        if(block.chainid == 11155111) {
            activeNetworkConfig = getSepoliaEthConfig();
        } else {
            activeNetworkConfig = getAnvilEthConfig();
        }
    }

    function getSepoliaEthConfig() public pure returns (NetworkConfig memory) {
        return NetworkConfig({
            wethUsdPriceFeed: 0x694AA1769357215DE4FAC081bf1f309aDC325306,
            wbtcUsdPriceFeed: 0x1b44F3514812d835EB1BDB0acB33d3fA3351Ee43,
            weth: 0xdd13E55209Fd76AfE204dBda4007C227904f0a81,
            wbtc: 0x8f3Cf7ad23Cd3CaDbD9735AFf958023239c6A063,
            deployerAddress: 0x531F5BF77Ee1CEA3158Fa3E31F8505DbCC3F3a1b
        });
    }
    function getAnvilEthConfig() public returns (NetworkConfig memory) {
        if (activeNetworkConfig.wethUsdPriceFeed != address(0)) return activeNetworkConfig;

        vm.startBroadcast();
        MockV3Aggregator wethUsdPriceFeedMocks  = new MockV3Aggregator(8, 2000e8);
        MockV3Aggregator wbtcUsdPriceFeedMocks  = new MockV3Aggregator(8, 2000e8);
        ERC20Mock wethMock = new ERC20Mock("weth", "WETH", msg.sender, 10e18);
        ERC20Mock wbtcMock = new ERC20Mock("wbtc", "WBTC", msg.sender, 10e18);
        vm.stopBroadcast();

        return NetworkConfig({
            wethUsdPriceFeed: address(wethUsdPriceFeedMocks),
            wbtcUsdPriceFeed: address(wbtcUsdPriceFeedMocks),
            weth: address(wethMock),
            wbtc: address(wbtcMock),
            deployerAddress: 0xf39Fd6e51aad88F6F4ce6aB8827279cffFb92266
        });
    }
}

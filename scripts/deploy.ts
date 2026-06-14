import pkg from "hardhat";
const { ethers } = pkg as any;

async function main() {
  const [deployer] = await ethers.getSigners();

  console.log("═══════════════════════════════════════════");
  console.log("  Deploying FlashArbitrage Contract");
  console.log("═══════════════════════════════════════════");
  console.log(`  Deployer : ${deployer.address}`);

  const balance = await ethers.provider.getBalance(deployer.address);
  console.log(`  Balance  : ${ethers.formatEther(balance)} ETH`);
  console.log("───────────────────────────────────────────");

  const Factory = await ethers.getContractFactory("FlashArbitrage");
  const contract = await Factory.deploy();
  await contract.waitForDeployment();

  const address = await contract.getAddress();
  const pool    = await contract.getPool();

  console.log(`✅ Contract deployed!`);
  console.log(`   Address  : ${address}`);
  console.log(`   Aave Pool: ${pool}`);
  console.log(`   Owner    : ${deployer.address}`);
  console.log("───────────────────────────────────────────");
  console.log(`\n📋 Hatua inayofuata:`);
  console.log(`   1. Ongeza FLASH_CONTRACT="${address}" kwenye .env yako`);
  console.log(`   2. Thibitisha kwenye BaseScan:`);
  console.log(`      npx hardhat verify --network base-sepolia ${address}`);
  console.log(`   3. Endesha bot: npm start\n`);
}

main().catch((err) => {
  console.error(err);
  process.exit(1);
});
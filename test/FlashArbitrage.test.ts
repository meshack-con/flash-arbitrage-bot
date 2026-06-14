// test/FlashArbitrage.test.ts
// Endesha: npx hardhat test
import { expect } from "chai";
import { ethers } from "hardhat";
import { FlashArbitrage } from "../typechain-types";

describe("FlashArbitrage", function () {
  let contract: FlashArbitrage;
  let owner: any;
  let stranger: any;

  beforeEach(async () => {
    [owner, stranger] = await ethers.getSigners();
    const Factory = await ethers.getContractFactory("FlashArbitrage");
    contract = await Factory.deploy() as FlashArbitrage;
    await contract.waitForDeployment();
  });

  // ── Ownership ──────────────────────────────────────────────────
  describe("Ownership", () => {
    it("owner lazima awe deployer", async () => {
      expect(await contract.owner()).to.equal(owner.address);
    });

    it("stranger hawezi kuita withdraw", async () => {
      const WETH = "0x4200000000000000000000000000000000000006";
      await expect(
        contract.connect(stranger).withdraw(WETH)
      ).to.be.revertedWith("FA: Si owner");
    });

    it("stranger hawezi kubadilisha owner", async () => {
      await expect(
        contract.connect(stranger).transferOwnership(stranger.address)
      ).to.be.revertedWith("FA: Si owner");
    });

    it("transferOwnership inafanya kazi vizuri", async () => {
      await contract.transferOwnership(stranger.address);
      expect(await contract.owner()).to.equal(stranger.address);
    });
  });

  // ── Pause / Unpause ────────────────────────────────────────────
  describe("Pause / Unpause", () => {
    it("owner anaweza kusimamisha contract", async () => {
      await contract.setPaused(true);
      expect(await contract.paused()).to.equal(true);
    });

    it("startArbitrage inashindwa wakati paused", async () => {
      await contract.setPaused(true);
      await expect(
        contract.startArbitrage(
          ethers.parseEther("1"),
          500,
          0
        )
      ).to.be.revertedWith("FA: Contract imesimamishwa");
    });
  });

  // ── Input Validation ───────────────────────────────────────────
  describe("Input Validation", () => {
    it("inakataa amountWETH = 0", async () => {
      await expect(
        contract.startArbitrage(0, 500, 0)
      ).to.be.revertedWith("FA: amountWETH lazima iwe > 0");
    });

    it("inakataa mkopo mkubwa kuliko MAX_LOAN", async () => {
      await expect(
        contract.startArbitrage(ethers.parseEther("101"), 500, 0)
      ).to.be.revertedWith("FA: Mkopo ni mkubwa sana");
    });

    it("inakataa direction isiyokuwa 0 au 1", async () => {
      await expect(
        contract.startArbitrage(ethers.parseEther("1"), 500, 2)
      ).to.be.revertedWith("FA: Direction ni 0 au 1 tu");
    });

    it("inakataa fee tier isiyotambuliwa", async () => {
      await expect(
        contract.startArbitrage(ethers.parseEther("1"), 999, 0)
      ).to.be.revertedWith("FA: Fee tier si sahihi");
    });
  });

  // ── View Functions ─────────────────────────────────────────────
  describe("View Functions", () => {
    it("getBalance inarudisha 0 kwa contract mpya", async () => {
      const WETH = "0x4200000000000000000000000000000000000006";
      const bal  = await contract.getBalance(WETH);
      expect(bal).to.equal(0n);
    });

    it("getPool inarudisha address si ya sifuri", async () => {
      const pool = await contract.getPool();
      expect(pool).to.not.equal(ethers.ZeroAddress);
    });
  });
});
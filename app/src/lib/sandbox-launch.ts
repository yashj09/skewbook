import { concatHex, getContractAddress, keccak256, toHex, type Hex } from "viem"

import { charterCreationCode } from "@/generated/charter-creation-code"
import { sandboxDeployment } from "@/generated/deployments"

// The low 14 address bits encode Uniswap v4 hook permissions.
// Charter implements beforeInitialize, beforeAddLiquidity, beforeRemoveLiquidity and beforeSwap.
const hookMask = 0x3fff
const charterFlags = 0x2a80

export async function prepareSandboxLaunch(
  constructorArgs: Hex,
  isOccupied: (address: Hex) => Promise<boolean>
) {
  const initCode = concatHex([charterCreationCode, constructorArgs])
  const bytecodeHash = keccak256(initCode)

  for (let candidate = 0; candidate < 1_000_000; candidate++) {
    if (candidate > 0 && candidate % 512 === 0) {
      await new Promise<void>((resolve) => setTimeout(resolve, 0))
    }
    const salt = toHex(candidate, { size: 32 })
    const address = getContractAddress({
      from: sandboxDeployment.create2Deployer,
      opcode: "CREATE2",
      salt,
      bytecodeHash,
    })
    if (
      (Number.parseInt(address.slice(-4), 16) & hookMask) === charterFlags &&
      !(await isOccupied(address))
    ) {
      return { salt, initCode, address }
    }
  }

  throw new Error(
    "Couldn’t find a vault address. Try again or contact the demo maintainer."
  )
}

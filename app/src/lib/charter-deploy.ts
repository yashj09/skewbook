import {
  concatHex,
  decodeFunctionData,
  encodeAbiParameters,
  getContractAddress,
  type Address,
  type Hex,
} from "viem"

import { charterAbi } from "@/generated/abis"
import { charterCreationCode } from "@/generated/charter-creation-code"
import { liveDeployment } from "@/generated/deployments"

const constructorInputs = charterAbi.find(
  (item) => item.type === "constructor"
)!.inputs

type ConstructorArgs = Parameters<
  typeof encodeAbiParameters<typeof constructorInputs>
>[1]

/** The linked creation code followed by the ABI-encoded constructor arguments. */
export function charterInitCode(args: ConstructorArgs): Hex {
  return concatHex([
    charterCreationCode,
    encodeAbiParameters(constructorInputs, args),
  ])
}

/** The address the CREATE2 deployer gives a Charter with these arguments and this salt. */
export function charterAddress(
  deployer: Address,
  salt: Hex,
  args: ConstructorArgs
): Address {
  return getContractAddress({
    opcode: "CREATE2",
    from: deployer,
    salt,
    bytecode: charterInitCode(args),
  })
}

/**
 * The constructor arguments of the live demo Charter, from deployments/unichain-sepolia.json.
 *
 * The bindings are plain fields of that file. The mandate is decoded from `calldataTightenBack`,
 * the recorded `tighten(Mandate)` call of gallery step h.5 that restores the mandate the vault was
 * deployed with.
 */
export function liveConstructorArgs(): ConstructorArgs {
  const tighten = decodeFunctionData({
    abi: charterAbi,
    data: liveDeployment.calldataTightenBack,
  })
  if (tighten.functionName !== "tighten") {
    throw new Error(`Expected a tighten call, got ${tighten.functionName}`)
  }

  return [
    liveDeployment.poolManager,
    {
      oracle: liveDeployment.oracle,
      owner: liveDeployment.owner,
      guardian: liveDeployment.guardian,
      timelock: liveDeployment.timelock,
      currency0: liveDeployment.token0,
      currency1: liveDeployment.token1,
      fee: liveDeployment.charterFee,
      tickSpacing: liveDeployment.charterTickSpacing,
    },
    tighten.args[0],
  ]
}

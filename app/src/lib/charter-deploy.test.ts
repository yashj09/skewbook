import { keccak256 } from "viem"
import { describe, expect, it } from "vitest"

import {
  charterCreationCode,
  charterCreationCodeHash,
} from "@/generated/charter-creation-code"
import { liveDeployment, sandboxDeployment } from "@/generated/deployments"
import { charterAddress, liveConstructorArgs } from "@/lib/charter-deploy"

describe("linked Charter creation code", () => {
  it("has no link placeholder left", () => {
    expect(charterCreationCode).toMatch(/^0x[0-9a-f]+$/)
  })

  it("hashes to the value the deployed SandboxFactory stores", () => {
    expect(keccak256(charterCreationCode)).toBe(charterCreationCodeHash)
    expect(charterCreationCodeHash).toBe(
      sandboxDeployment.charterCreationCodeHash
    )
  })

  it("reproduces the live Charter address through the CREATE2 deployer", () => {
    expect(liveDeployment.create2Deployer).toBe(
      "0x4e59b44847b379578588920cA78FbF26c0B4956C"
    )

    const address = charterAddress(
      liveDeployment.create2Deployer,
      liveDeployment.charterSalt,
      liveConstructorArgs()
    )

    expect(address).toBe("0x71BF2e19C16d7456857F8F6DC9ea241Bd3072A80")
    expect(address).toBe(liveDeployment.charter)
  })

  it("gives a different address when a constructor argument changes", () => {
    const [manager, bindings, mandate] = liveConstructorArgs()
    const address = charterAddress(
      liveDeployment.create2Deployer,
      liveDeployment.charterSalt,
      [manager, { ...bindings, timelock: bindings.timelock + 1 }, mandate]
    )

    expect(address).not.toBe(liveDeployment.charter)
  })
})

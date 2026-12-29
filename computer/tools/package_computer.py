"""Package the M1 with firmware and a minimal operating system."""

from archives import ROOT, pack, select
import firmware


def computer():
    firmware.build()
    firmware.kernel()
    version = (ROOT / "computer/VERSION").read_text().strip()
    files = select("core/VERSION", "core/d2.lua", "core/d2/*.lua", "core/vm/*.lua")
    files.update(select("computer/VERSION", "computer/machine/*.lua", "computer/sdk/**/*.h",
                        "computer/firmware/*.c", "computer/firmware/*.h", "computer/fonts/unifont.bitmap",
                        "computer/licenses/*.txt", "computer/host/*.lua", "computer/examples/kernel/*.c", "computer/examples/kernel/*.h",
                        "core/sdk/d2_vm.h", "core/README.md"))
    files["build/kernel.img"] = firmware.KERNEL
    files["build/programs/bios.d2"] = firmware.BIOS
    return pack("Peka-Computer", version, files, "computer/README.md")


if __name__ == "__main__":
    computer()

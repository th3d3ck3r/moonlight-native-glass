"""Read the CPU architectures of a Mach-O file without running lipo.

Used by the bundle thinning and bundle checks, so a missing, slow or
interrupted `lipo` cannot stop a build just to answer "which CPUs is this for".
"""
import struct

_CPU = {0x0100000C: "arm64", 0x01000007: "x86_64", 0x0000000C: "arm", 0x00000007: "i386"}
_THIN_LE = {b"\xcf\xfa\xed\xfe", b"\xce\xfa\xed\xfe"}
_THIN_BE = {b"\xfe\xed\xfa\xcf", b"\xfe\xed\xfa\xce"}
_FAT = {b"\xca\xfe\xba\xbe": 20, b"\xca\xfe\xba\xbf": 32}


def _name(cputype, subtype):
    name = _CPU.get(cputype, f"cpu{cputype:#x}")
    if name == "arm64" and (subtype & 0xFF) == 2:
        return "arm64e"
    return name


def archs(path):
    """Return the set of architecture names, or None if this is not Mach-O."""
    with open(path, "rb") as handle:
        header = handle.read(8)
        if len(header) < 8:
            return None
        magic = header[:4]
        if magic in _THIN_LE:
            cputype, subtype = struct.unpack("<iI", header[4:8] + handle.read(4))
            return {_name(cputype & 0xFFFFFFFF, subtype)}
        if magic in _THIN_BE:
            cputype, subtype = struct.unpack(">iI", header[4:8] + handle.read(4))
            return {_name(cputype & 0xFFFFFFFF, subtype)}
        if magic in _FAT:
            count = struct.unpack(">I", header[4:8])[0]
            if not 0 < count < 32:  # Java class files share the fat magic
                return None
            size = _FAT[magic]
            entries = handle.read(count * size)
            result = set()
            for index in range(count):
                cputype, subtype = struct.unpack(">II", entries[index * size:index * size + 8])
                result.add(_name(cputype, subtype))
            return result
    return None

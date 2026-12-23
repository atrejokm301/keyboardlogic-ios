#!/usr/bin/env python3
"""Kirinki-110M's last layer (the TDT joint), taken from its trainable version for the keyboard's word hints (beta 31).

    /usr/bin/python3 -I Tools/kirinki-joint.py kirinki-110m.nemo Kirinki/kirinki-joint.bin

The one in Kirinki's iPhone files (JointDecision.mlmodelc) answers with one guess and its probability; hints need the
runners-up. Source: huggingface.co/FeanorLabs/Kirinki-110M, nemo/kirinki-110m.nemo (459,243,520 bytes) at commit
88389c943868e346a8588d456ee0163779a4be43, CC BY 4.0 (Kirinki-110M by Feanor Labs / Auri, built on NVIDIA
Parakeet-TDT-CTC-110M). Changed only in form: the same numbers, written one after another.

The .nemo is a tar with a PyTorch checkpoint, which is a Python pickle: read here with an allow-list, so nothing in the
file can run. File written: "KJ01", then 32-bit floats, rows first: joint.enc weight (640x512) and bias, joint.pred weight
(640x640) and bias, joint.joint_net.2 weight (1030x640) and bias.
"""
import array, collections, hashlib, io, pickle, sys, tarfile, zipfile

WANTED = [("joint.enc.weight", (640, 512)), ("joint.enc.bias", (640,)), ("joint.pred.weight", (640, 640)), ("joint.pred.bias", (640,)),
          ("joint.joint_net.2.weight", (1030, 640)), ("joint.joint_net.2.bias", (1030,))]


class Storage:
    def __init__(self, kind, key, count):
        self.kind, self.key, self.count = kind, key, count


class Safe(pickle.Unpickler):
    ALLOWED = {
        ("collections", "OrderedDict"): collections.OrderedDict,
        ("torch._utils", "_rebuild_tensor_v2"): lambda storage, offset, size, stride, *rest: (storage, offset, tuple(size), tuple(stride)),
    }

    def find_class(self, module, name):
        if (module, name) in self.ALLOWED:
            return self.ALLOWED[(module, name)]
        if module == "torch" and name.endswith("Storage"):
            return name
        raise pickle.UnpicklingError(f"not allowed: {module}.{name}")

    def persistent_load(self, saved):
        _, kind, key, _, count = saved
        return Storage(kind, key, count)


def main(nemo, out):
    with tarfile.open(nemo) as tar:
        member = next(m for m in tar.getmembers() if m.name.endswith("model_weights.ckpt"))
        blob = io.BytesIO(tar.extractfile(member).read())
    with zipfile.ZipFile(blob) as z:
        root = next(n for n in z.namelist() if n.endswith("/data.pkl"))[: -len("data.pkl")]
        tensors = Safe(io.BytesIO(z.read(root + "data.pkl"))).load()
        result = b"KJ01"
        for name, shape in WANTED:
            storage, offset, size, stride = tensors[name]
            rows_first = tuple(([1] + [size[1]])[::-1]) if len(size) == 2 else (1,)
            assert size == shape and stride == rows_first and storage.kind == "FloatStorage", (name, size, stride, storage.kind)
            numbers = array.array("f")
            numbers.frombytes(z.read(f"{root}data/{storage.key}"))
            if sys.byteorder != "little":
                numbers.byteswap()
            count = 1
            for n in size:
                count *= n
            result += numbers[offset : offset + count].tobytes()
    with open(out, "wb") as f:
        f.write(result)
    print(len(result), "bytes", hashlib.sha256(result).hexdigest())


if __name__ == "__main__":
    main(*sys.argv[1:3])

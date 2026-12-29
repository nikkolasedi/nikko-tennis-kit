"""Rebuilds the BlazePose Core ML models from Google's own files (Apache 2.0).

Python 3.11: pip install torch==2.7.0 coremltools==9.0 tflite ai-edge-litert numpy opencv-python-headless
npm pack @mediapipe/pose@0.5.1675469404, unpack it and pass the package folder:
    python convert_blazepose.py package full heavy
Reads the TensorFlow Lite graph, builds the same network in PyTorch, checks that both give
the same numbers, and converts that to Core ML.
"""
import sys

import numpy as np
import tflite
import torch
import torch.nn.functional as F
from tflite.BuiltinOperator import BuiltinOperator as Op
from tflite.TensorType import TensorType

OPS = {v: k for k, v in vars(Op).items() if not k.startswith("_")}


class Graph(torch.nn.Module):
    def __init__(self, path):
        super().__init__()
        self.model = tflite.Model.GetRootAsModel(open(path, "rb").read(), 0)
        g = self.graph = self.model.Subgraphs(0)
        self.steps, self.alias = [], {}
        const = {}
        for i in range(g.TensorsLength()):
            t = g.Tensors(i)
            raw = self.model.Buffers(t.Buffer()).DataAsNumpy()
            if isinstance(raw, int) or len(raw) == 0:
                continue
            kind = {TensorType.FLOAT32: np.float32, TensorType.FLOAT16: np.float16, TensorType.INT32: np.int32}[t.Type()]
            const[i] = np.frombuffer(raw.tobytes(), kind).reshape([t.Shape(k) for k in range(t.ShapeLength())])
        for i in range(g.OperatorsLength()):
            o = g.Operators(i)
            code = self.model.OperatorCodes(o.OpcodeIndex())
            name = OPS[max(code.BuiltinCode(), code.DeprecatedBuiltinCode())]
            ins, out = [o.Inputs(k) for k in range(o.InputsLength())], o.Outputs(0)
            if name == "DEQUANTIZE":
                const[out] = const[ins[0]].astype(np.float32)
                continue
            opt = None
            table = o.BuiltinOptions()
            if name in ("CONV_2D", "DEPTHWISE_CONV_2D", "ADD", "RESIZE_BILINEAR", "MAX_POOL_2D"):
                cls = {"CONV_2D": tflite.Conv2DOptions, "DEPTHWISE_CONV_2D": tflite.DepthwiseConv2DOptions, "ADD": tflite.AddOptions,
                       "RESIZE_BILINEAR": tflite.ResizeBilinearOptions, "MAX_POOL_2D": tflite.Pool2DOptions}[name]
                opt = cls()
                opt.Init(table.Bytes, table.Pos)
            step = {"op": name, "in": ins, "out": out}
            if name in ("CONV_2D", "DEPTHWISE_CONV_2D"):
                w = const[ins[1]]
                deep = name == "DEPTHWISE_CONV_2D"
                w = w.transpose(3, 0, 1, 2) if deep else w.transpose(0, 3, 1, 2)
                step.update(w=self.keep(i, "w", w), b=self.keep(i, "b", const[ins[2]]), stride=(opt.StrideH(), opt.StrideW()),
                            groups=w.shape[0] if deep else 1, same=opt.Padding() == 0, act=opt.FusedActivationFunction(), k=w.shape[2:])
                assert opt.DilationHFactor() == 1 and (not deep or opt.DepthMultiplier() == 1)
            elif name == "ADD":
                step["act"] = opt.FusedActivationFunction()
                for k in ins:
                    if k in const:
                        c = const[k]
                        step["const"] = self.keep(i, "c", c.transpose(0, 3, 1, 2) if c.ndim == 4 else c)
            elif name == "PAD":
                p = const[ins[1]]
                step["pad"] = [int(v) for v in (p[2][0], p[2][1], p[1][0], p[1][1], p[3][0], p[3][1])]
            elif name == "RESIZE_BILINEAR":
                step.update(size=[int(v) for v in const[ins[1]]], corners=bool(opt.AlignCorners()), half=bool(opt.HalfPixelCenters()))
                assert step["half"] and not step["corners"], "resize mode"
            elif name == "MAX_POOL_2D":
                step.update(k=(opt.FilterHeight(), opt.FilterWidth()), stride=(opt.StrideH(), opt.StrideW()), same=opt.Padding() == 0)
            elif name == "RESHAPE":
                step["shape"] = [g.Tensors(out).Shape(k) for k in range(g.Tensors(out).ShapeLength())]
            else:
                assert name == "LOGISTIC", name
            self.steps.append(step)
        self.source = g.Inputs(0)
        self.results = {g.Tensors(g.Outputs(k)).Name().decode(): g.Outputs(k) for k in range(g.OutputsLength())}
        self.wanted = ["Identity", "Identity_1", "Identity_3", "Identity_4"]  # all but the segmentation
        # Leave out everything that only feeds the segmentation.
        need, kept = {self.results[n] for n in self.wanted}, []
        for s in reversed(self.steps):
            if s["out"] in need:
                kept.append(s)
                need.update(s["in"])
        self.steps = kept[::-1]

    def keep(self, i, kind, value):
        name = f"{kind}{i}"
        self.register_buffer(name, torch.from_numpy(np.array(value, dtype=np.float32)))
        return name

    @staticmethod
    def same(x, k, stride):
        pads = []
        for size, kk, s in ((x.shape[3], k[1], stride[1]), (x.shape[2], k[0], stride[0])):
            size = int(size)
            total = max((-(-size // s) - 1) * s + kk - size, 0)
            pads += [total // 2, total - total // 2]
        return pads

    def forward(self, image):
        v = {self.source: image}
        act = {0: lambda x: x, 1: F.relu, 3: lambda x: torch.clamp(x, 0, 6)}
        for s in self.steps:
            x = v.get(s["in"][0])
            op = s["op"]
            if op.endswith("CONV_2D"):
                if s["same"]:
                    p = self.same(x, s["k"], s["stride"])
                    if any(p):
                        x = F.pad(x, p)
                y = act[s["act"]](F.conv2d(x, getattr(self, s["w"]), getattr(self, s["b"]), s["stride"], 0, 1, s["groups"]))
            elif op == "ADD":
                a = [v[k] for k in s["in"] if k in v]
                y = act[s["act"]](a[0] + (a[1] if len(a) > 1 else getattr(self, s["const"])))
            elif op == "PAD":
                y = F.pad(x, s["pad"])
            elif op == "RESIZE_BILINEAR":
                y = F.interpolate(x, size=s["size"], mode="bilinear", align_corners=False)
            elif op == "MAX_POOL_2D":
                if s["same"]:
                    p = self.same(x, s["k"], s["stride"])
                    assert not any(p)
                y = F.max_pool2d(x, s["k"], s["stride"])
            elif op == "RESHAPE":
                y = (x.permute(0, 2, 3, 1) if x.dim() == 4 else x).reshape(s["shape"])
            else:
                y = torch.sigmoid(x)
            v[s["out"]] = y
        out = [v[self.results[n]] for n in self.wanted]
        points = out[0].reshape(39, 5)
        score = out[1].reshape(1)
        heat = out[2][0]  # 39 x 64 x 64
        return points, score, heat, out[3].reshape(39, 3)


def reference(path, image):
    from ai_edge_litert.interpreter import Interpreter
    i = Interpreter(path)
    i.allocate_tensors()
    i.set_tensor(i.get_input_details()[0]["index"], image)
    i.invoke()
    d = {o["name"]: i.get_tensor(o["index"]) for o in i.get_output_details()}
    return d["Identity"].reshape(39, 5), d["Identity_1"].reshape(1), d["Identity_3"][0].transpose(2, 0, 1), d["Identity_4"].reshape(39, 3)


if __name__ == "__main__":
    import coremltools as ct
    import cv2
    for name in sys.argv[2:]:
        path = f"{sys.argv[1]}/pose_landmark_{name}.tflite"
        net = Graph(path).eval()
        picture = cv2.imread("check.png")  # any square picture of a person
        picture = cv2.cvtColor(cv2.resize(picture, (256, 256)), cv2.COLOR_BGR2RGB)[None].astype(np.float32) / 255
        with torch.no_grad():
            mine = net(torch.from_numpy(picture).permute(0, 3, 1, 2))
        for label, a, b in zip(("points", "score", "heat", "space"), mine, reference(path, picture)):
            print(name, label, "largest difference", float(np.abs(a.numpy() - b).max()), "of", float(np.abs(b).max()))
        with torch.no_grad():
            traced = torch.jit.trace(net, torch.rand(1, 3, 256, 256))
        result = ct.convert(
            traced,
            inputs=[ct.ImageType("image", shape=(1, 3, 256, 256), scale=1 / 255, color_layout=ct.colorlayout.RGB)],
            outputs=[ct.TensorType(n, dtype=np.float32) for n in ("points", "score", "heat", "space")],
            minimum_deployment_target=ct.target.iOS17, compute_precision=ct.precision.FLOAT16)
        result.author = "BlazePose by Google (Apache License 2.0), converted for Nikko Tennis KIT"
        result.license = "Apache-2.0"
        result.short_description = "39 body points in a 256 x 256 picture of one person, and in metres around the hips"
        result.save(f"BlazePose{name.capitalize()}.mlpackage")

"""Rebuilds NikkoTennisKit/Resources/HandheldDetector.mlpackage from YOLOX-S (Apache 2.0).

Python 3.11: pip install torch==2.7.0 torchvision==0.22.0 coremltools==9.0 opencv-python-headless loguru tabulate psutil thop pycocotools setuptools tensorboard
Get https://github.com/Megvii-BaseDetection/YOLOX/archive/refs/tags/0.3.0.tar.gz (unpack here) and
https://github.com/Megvii-BaseDetection/YOLOX/releases/download/0.1.1rc0/yolox_s.pth
"""
import sys

import coremltools as ct
import numpy as np
import torch

sys.path.insert(0, "YOLOX-0.3.0")
from yolox.exp import get_exp
from yolox.models.network_blocks import SiLU
from yolox.utils import replace_module

SIZE = 416
# COCO: racket first, then other things a hand can hold.
KEEP = [38, 29, 34, 41, 43, 45, 64, 65, 67, 73]


class Detector(torch.nn.Module):
    """Boxes as 0...1 of the picture (centre x, centre y, width, height) and scores per class."""

    def __init__(self, model):
        super().__init__()
        self.model = model
        grids, strides = [], []
        for stride in (8, 16, 32):
            n = SIZE // stride
            y, x = torch.meshgrid(torch.arange(n), torch.arange(n), indexing="ij")
            grids.append(torch.stack((x, y), 2).view(1, -1, 2))
            strides.append(torch.full((1, n * n, 1), stride))
        self.register_buffer("grid", torch.cat(grids, 1).float())
        self.register_buffer("stride", torch.cat(strides, 1).float())
        self.register_buffer("keep", torch.tensor(KEEP))

    def forward(self, image):
        out = self.model(image)
        center = (out[..., :2] + self.grid) * self.stride / SIZE
        size = torch.exp(out[..., 2:4]) * self.stride / SIZE
        scores = out[..., 4:5] * torch.index_select(out[..., 5:], 2, self.keep)
        return torch.cat((center, size), -1)[0], scores[0]


model = get_exp("YOLOX-0.3.0/exps/default/yolox_s.py", None).get_model()
model.load_state_dict(torch.load("yolox_s.pth", map_location="cpu", weights_only=False)["model"])
model.eval()
model = replace_module(model, torch.nn.SiLU, SiLU)
model.head.decode_in_inference = False
traced = torch.jit.trace(Detector(model).eval(), torch.rand(1, 3, SIZE, SIZE) * 255)
result = ct.convert(
    traced,
    inputs=[ct.ImageType("image", shape=(1, 3, SIZE, SIZE), color_layout=ct.colorlayout.BGR)],
    outputs=[ct.TensorType("boxes", dtype=np.float32), ct.TensorType("scores", dtype=np.float32)],
    minimum_deployment_target=ct.target.iOS17,
    compute_precision=ct.precision.FLOAT16,
)
result.author = "YOLOX-S by Megvii (Apache License 2.0), converted for Nikko Tennis KIT"
result.license = "Apache-2.0"
result.save("HandheldDetector.mlpackage")

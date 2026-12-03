# Makes the Core ML model behind "Enhance Image Quality": Real-ESRGAN's small general model
# (realesr-general-x4v3, about 1.2 million weights), which makes a picture 4 times as wide
# and tall and sharpens it, built for real photos rather than drawings.
#
# Run once, from the repo root, in a throwaway Python environment (the app needs none of it):
#
#   python3 -m venv /tmp/enhance-env
#   /tmp/enhance-env/bin/pip install "torch==2.7.0" "coremltools==9.0" numpy
#   mkdir /tmp/enhance-weights && cd /tmp/enhance-weights
#   curl -LO https://github.com/xinntao/Real-ESRGAN/releases/download/v0.2.5.0/realesr-general-x4v3.pth
#   curl -LO https://github.com/xinntao/Real-ESRGAN/releases/download/v0.2.5.0/realesr-general-wdn-x4v3.pth
#   cd - && /tmp/enhance-env/bin/python -I Scripts/make-enhance-model.py /tmp/enhance-weights
#
# It writes Polka/Polka/Models/RealESRGANGeneral.mlpackage, which Xcode compiles into the app.
# An optional second argument writes it somewhere else instead, for trying out changes.
#
# What it does, as Real-ESRGAN's own inference_realesrgan.py does by default: the model and its
# denoising twin (the "wdn" one) are blended half and half, weight by weight (Real-ESRGAN calls
# this deep network interpolation, its --denoise_strength 0.5), so grain and JPEG blocks are
# smoothed without the picture going waxy. The input is a fixed square tile (TILE below), since
# the Neural Engine runs a fixed size fastest; Polka cuts a picture into overlapping tiles of
# this size (ImageEnhancing in Storage), so change both together. Pixels go in and come out as
# 8-bit RGB images, so Core ML does the scaling to and from 0...1. There are two outputs: the
# tile 4 times as large ("enhanced4x") and the same averaged down to twice as large, each 2 x 2
# block of pixels made one ("enhanced2x"), so 2x is done on the Neural Engine too, before the
# result is rounded to 8 bits.
#
# Real-ESRGAN: Copyright (c) 2021, Xintao Wang, BSD 3-Clause License
# (https://github.com/xinntao/Real-ESRGAN). The network below is its SRVGGNetCompact, written out
# again with the same layers so the weights load into it.

import os
import sys

import coremltools as ct
import numpy as np
import torch
from torch import nn
from torch.nn import functional as F

TILE = int(os.environ.get("ENHANCE_TILE", "512"))  # the input tile's side, in pixels
SCALE = 4
DENOISE = 0.5  # 1 is the plain model, 0 the denoising one


class SRVGGNetCompact(nn.Module):
    def __init__(self, num_in_ch=3, num_out_ch=3, num_feat=64, num_conv=32, upscale=4):
        super().__init__()
        self.upscale = upscale
        self.body = nn.ModuleList()
        self.body.append(nn.Conv2d(num_in_ch, num_feat, 3, 1, 1))
        self.body.append(nn.PReLU(num_parameters=num_feat))
        for _ in range(num_conv):
            self.body.append(nn.Conv2d(num_feat, num_feat, 3, 1, 1))
            self.body.append(nn.PReLU(num_parameters=num_feat))
        self.body.append(nn.Conv2d(num_feat, num_out_ch * upscale * upscale, 3, 1, 1))
        self.upsampler = nn.PixelShuffle(upscale)

    def forward(self, x):
        out = x
        for layer in self.body:
            out = layer(out)
        out = self.upsampler(out)
        return out + F.interpolate(x, scale_factor=self.upscale, mode="nearest")


class ForCoreML(nn.Module):
    """Clamps the result to 0...1, halves a copy, and turns both into 0...255 for image outputs."""

    def __init__(self, net):
        super().__init__()
        self.net = net

    def forward(self, x):
        enhanced = torch.clamp(self.net(x), 0, 1)
        return enhanced * 255, F.avg_pool2d(enhanced, 2) * 255


def load(path):
    state = torch.load(path, map_location="cpu", weights_only=True)
    return state.get("params_ema", state.get("params", state))


def main():
    if len(sys.argv) < 2:
        sys.exit("Usage: make-enhance-model.py <folder with the two .pth files> [output .mlpackage]")
    weights = sys.argv[1]
    plain = load(os.path.join(weights, "realesr-general-x4v3.pth"))
    denoising = load(os.path.join(weights, "realesr-general-wdn-x4v3.pth"))
    blended = {key: DENOISE * plain[key] + (1 - DENOISE) * denoising[key] for key in plain}

    net = SRVGGNetCompact()
    net.load_state_dict(blended, strict=True)
    model = ForCoreML(net).eval()

    example = torch.rand(1, 3, TILE, TILE)
    traced = torch.jit.trace(model, example)
    converted = ct.convert(
        traced,
        inputs=[ct.ImageType(name="image", shape=(1, 3, TILE, TILE), scale=1 / 255,
                             color_layout=ct.colorlayout.RGB)],
        outputs=[ct.ImageType(name="enhanced4x", color_layout=ct.colorlayout.RGB),
                 ct.ImageType(name="enhanced2x", color_layout=ct.colorlayout.RGB)],
        minimum_deployment_target=ct.target.macOS14,
        compute_precision=ct.precision.FLOAT16,
        convert_to="mlprogram",
    )
    converted.author = "Xintao Wang (Real-ESRGAN), converted for Polka"
    converted.license = "BSD 3-Clause License, Copyright (c) 2021, Xintao Wang"
    converted.short_description = (
        f"Real-ESRGAN realesr-general-x4v3, blended with its wdn twin at {DENOISE}: "
        f"a {TILE} x {TILE} RGB tile in, {TILE * SCALE} x {TILE * SCALE} out, and that halved."
    )

    default = os.path.join("Polka", "Polka", "Models", "RealESRGANGeneral.mlpackage")
    output = sys.argv[2] if len(sys.argv) > 2 else default
    converted.save(output)

    # A check against PyTorch itself on a picture-like input, so a bad conversion shows here.
    from PIL import Image
    pixels = (np.random.default_rng(1).random((TILE, TILE, 3)) * 255).astype(np.uint8)
    expected = model(torch.from_numpy(pixels).permute(2, 0, 1)[None].float() / 255)
    got = converted.predict({"image": Image.fromarray(pixels)})
    for name, wanted in zip(["enhanced4x", "enhanced2x"], expected):
        wanted = wanted[0].permute(1, 2, 0).detach().numpy()
        image = np.asarray(got[name].convert("RGB"), dtype=np.float32)
        assert image.shape == wanted.shape, (name, image.shape, wanted.shape)
        print(f"{name}: mean difference from PyTorch {np.abs(image - wanted).mean():.2f} of 255")
    print(f"Wrote {output}")


if __name__ == "__main__":
    main()

#!/usr/bin/env python3
"""Locate Hinge controls in an iPhone Mirroring screenshot."""

import sys
import numpy as np
from PIL import Image


def die(message):
    print(f"image-detect: {message}", file=sys.stderr)
    raise SystemExit(1)


def load(path):
    try:
        return Image.open(path).convert("L")
    except Exception as exc:
        die(f"cannot read {path}: {exc}")


def find_like(image):
    width, height = image.size
    pixels = image.load()
    radius = max(18, round(width * 0.052))
    candidates = []
    for y in range(round(height * 0.27), round(height * 0.91), 4):
        for x in range(round(width * 0.82), round(width * 0.87), 4):
            inner = inner_white = annulus = annulus_dark = 0
            for dy in range(-radius, radius + 1, 3):
                for dx in range(-radius, radius + 1, 3):
                    distance = dx * dx + dy * dy
                    if distance <= (radius * 0.55) ** 2:
                        inner += 1
                        value = pixels[x + dx, y + dy]
                        inner_white += value > 180
                    elif distance <= radius * radius:
                        annulus += 1
                        annulus_dark += pixels[x + dx, y + dy] < 72
            dark_fraction = annulus_dark / annulus
            white_fraction = inner_white / inner
            if dark_fraction > 0.72 and white_fraction > 0.08:
                score = dark_fraction * 2 + white_fraction
                candidates.append((score, x, y))
    if not candidates:
        die("like button not found")
    best_score = max(item[0] for item in candidates)
    strong = [item for item in candidates if item[0] >= best_score * 0.82]
    # Nearby scan points describe the same circular control. Group them by Y,
    # choose the first visible control, then return that cluster's centre. The
    # previous min(Y) choice tapped the upper edge instead of the icon centre.
    groups = []
    for candidate in sorted(strong, key=lambda item: item[2]):
        if not groups or candidate[2] - groups[-1][-1][2] > radius:
            groups.append([])
        groups[-1].append(candidate)
    group = groups[0]
    total = sum(item[0] for item in group)
    x = round(sum(item[1] * item[0] for item in group) / total)
    y = round(sum(item[2] * item[0] for item in group) / total)
    return x, y


def integral(mask):
    """Summed-area table with a zero border for fast rectangle queries."""
    return np.pad(mask.cumsum(axis=0).cumsum(axis=1), ((1, 0), (1, 0)))


def rectangle_fraction(table, left, top, right, bottom):
    hits = table[bottom, right] - table[top, right] - table[bottom, left] + table[top, left]
    return hits / ((right - left) * (bottom - top))


def find_send(image):
    width, height = image.size
    values = np.asarray(image)
    dark = integral(values < 62)
    white = integral(values > 190)
    button_w, button_h = round(width * 0.46), round(height * 0.042)
    candidates = []
    # The sheet can be embedded at several vertical positions. On profiles with
    # taller media, Hinge places Send as low as ~91% of the captured window.
    for cy in range(round(height * 0.48), round(height * 0.94), 4):
        for cx in range(round(width * 0.58), round(width * 0.72), 4):
            left, right = cx - button_w // 2, cx + button_w // 2
            top, bottom = cy - button_h // 2, cy + button_h // 2
            inside = rectangle_fraction(dark, left, top, right, bottom)
            above = rectangle_fraction(dark, left, max(0, top - button_h), right, top)
            below = rectangle_fraction(dark, left, bottom, right, min(height, bottom + button_h))
            white_text = rectangle_fraction(white, left, top, right, bottom)
            # The control is a dark pill with white label text and clear space
            # immediately above and below. This rejects dark areas in photos.
            if inside > 0.68 and white_text > 0.02 and above < 0.25 and below < 0.25:
                candidates.append((inside - 0.35 * (above + below), cx, cy))
    if not candidates:
        die("send button not found")
    _, x, y = max(candidates)
    return x, y


if len(sys.argv) != 3 or sys.argv[1] not in {"like", "send"}:
    die("usage: image-detect.py <like|send> <screenshot.png>")

image = load(sys.argv[2])
point = find_like(image) if sys.argv[1] == "like" else find_send(image)
print(*point)

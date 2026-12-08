#!/usr/bin/env python3
import argparse, json, os

def clamp_q(val, bits):
    lo = -(1 << (bits - 1))
    hi = (1 << (bits - 1)) - 1
    return max(lo, min(hi, val))

def silu_q(x_int8):
    if x_int8 <= 0:
        return 0
    return x_int8

def conv2d_3x3_golden(act, weights, quant_bits=8, shift=2):
    # act: 4x4 INT8, weights: 4 filters x 9 weights (3x3), output: 4x4x4 INT8 (same-padded)
    out = [[[0 for _ in range(4)] for _ in range(4)] for _ in range(4)]
    for oc in range(4):
        for y in range(4):
            for x in range(4):
                acc = 0
                for ky in range(3):
                    for kx in range(3):
                        iy = y + ky - 1
                        ix = x + kx - 1
                        a = act[iy][ix] if (0 <= iy < 4 and 0 <= ix < 4) else 0
                        w = clamp_q(weights[oc][ky * 3 + kx], quant_bits)
                        acc += a * w
                q = clamp_q(silu_q(acc >> shift), 8)
                out[oc][y][x] = q
    return out

def decode_detections(feat_4x4x4, conf_thresh=10):
    dets = []
    for y in range(4):
        for x in range(4):
            scores = [feat_4x4x4[c][y][x] for c in range(4)]
            best_c = max(range(4), key=lambda c: scores[c])
            if scores[best_c] >= conf_thresh:
                dets.append({"cx": x + 0.5, "cy": y + 0.5, "cls": best_c, "score": scores[best_c]})
    dets.sort(key=lambda d: d["score"], reverse=True)
    return dets

def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--out", required=True)
    ap.add_argument("--bits", type=int, default=8, choices=[4, 8])
    args = ap.parse_args()
    os.makedirs(args.out, exist_ok=True)

    act = [
        [12, -4, 18,  7],
        [ 5, 22, -8, 11],
        [ 9, 14, 16, -3],
        [-2,  6, 15, 20],
    ]
    weights = [
        [ 1,  2,  1,  0,  3,  0, -1,  1,  2],
        [-1,  1,  0,  2,  1, -1,  0,  2,  1],
        [ 2,  0, -1,  1,  2,  1,  1, -1,  0],
        [ 0,  1,  2, -1,  1,  3,  2,  0, -1],
    ]
    if args.bits == 4:
        weights = [[clamp_q(w, 4) for w in flt] for flt in weights]

    golden = conv2d_3x3_golden(act, weights, quant_bits=args.bits, shift=2)
    dets = decode_detections(golden, conf_thresh=12)

    with open(os.path.join(args.out, "act.hex"), "w") as f:
        for row in act:
            for v in row:
                f.write(f"{v & 0xff:02x}\n")

    with open(os.path.join(args.out, "weights.hex"), "w") as f:
        for flt in weights:
            for w in flt:
                f.write(f"{w & 0xff:02x}\n")

    with open(os.path.join(args.out, "golden.hex"), "w") as f:
        for oc in range(4):
            for y in range(4):
                for x in range(4):
                    f.write(f"{golden[oc][y][x] & 0xff:02x}\n")

    with open(os.path.join(args.out, "detections.json"), "w") as f:
        json.dump(dets, f, indent=2)
    print(f"QUANT_GOLDEN bits={args.bits} dets={len(dets)} top_score={dets[0]['score'] if dets else 0}")

if __name__ == "__main__":
    main()

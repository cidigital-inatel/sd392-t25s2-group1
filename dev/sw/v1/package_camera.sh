#!/usr/bin/env bash
# Build a portable PetaLinux input kit on the host. Does not build the SD image.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/../../.."
out=dev/hw/v1/build
name=zcu102-v1-gemm16-ov7670-petalinux.tar.gz
model=dev/application/v1/model/yolo11n_pcb_personalizado_5classes_best.onnx
mkdir -p "$out"
tmp=$(mktemp -d "$out/pkg.XXXXXXXX")
trap 'rm -f -- "$tmp/pcb.npz" "$tmp/$name"; rmdir -- "$tmp"' EXIT
python3 dev/hw/v1/scripts/release_gemm.py
python3 dev/sw/v1/yolo/gemm_runtime.py "$model" "$tmp/pcb.npz"
python3 dev/sw/v1/yolo/check_plan.py "$model" "$tmp/pcb.npz"
python3 dev/sw/v1/yolo/self_test.py --model "$tmp/pcb.npz" --backend emulate
python3 dev/sw/v1/yolo/test_classifier.py --export "$out/classifier"
mv "$tmp/pcb.npz" "$out/pcb.npz"
tar -czf "$tmp/$name" --exclude=__pycache__ --exclude='*.pyc' \
    LICENSE doc/{zcu102-yolo-camera.md,img/v1-web-emulacao.png} \
    "$out"/classifier/{mnist.npz,digit-1.npy,digit-3.npy} \
    "$model" "$out/pcb.npz" dev/hw/v1/releases/camera_gemm \
    dev/hw/v1/{docs/gemm16.md,scripts/release_gemm.py} dev/hw/camera/README.md \
    dev/sw/v0/cnn_mnist/{driver/COPYING,docs/pinagem-zcu102-v0.1.pdf} \
    dev/sw/camera/{*.py,*.sh,*.c,*.bb,*.cfg,*.dtsi,Makefile} \
    dev/sw/v1/{driver/*.c,driver/*.h,driver/Makefile,petalinux,npu_tile.py,install_in_petalinux.sh} \
    dev/sw/v1/yolo/{README.md,check_plan.py,gemm_runtime.py,pcb_shape.py,run_graph.py,pcb_yolo.py,web.py,index.html,self_test.py,fixtures,requirements.txt}
mv "$tmp/$name" "$out/$name"
(cd "$out" && sha256sum "$name" > "$name.sha256" && sha256sum -c "$name.sha256")
echo "Kit: $out/$name"

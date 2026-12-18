# SPDX-License-Identifier: Apache-2.0
"""Check the Vivado handoff and publish it from a local build when requested."""
import argparse
import hashlib
import json
from pathlib import Path
import re
import shutil
import xml.etree.ElementTree as ET
import zipfile

HWH = "mpsoc_preset.hwh"
REPORTS = tuple(f"reports/{name}_routed.rpt" for name in ("timing", "drc", "check_timing", "utilization"))


class Product:
    """File names and extra checks for the v0 hardware, with or without the OV7670."""
    def __init__(self, camera):
        self.camera = camera
        self.name = "zcu102_cnn_ov7670" if camera else "zcu102_cnn_mnist"
        self.xsa, self.bit, self.hwh = (f"{self.name}.{suffix}" for suffix in ("xsa", "bit", "hwh"))
        self.build = "build/cnn_ov7670_delivery" if camera else "build/cnn_mnist_delivery"
        self.release = "releases/ov7670" if camera else "releases"
        self.reports = REPORTS
        self.addresses = {"axi_dma_0": 0xA0000000, "cnn_reset_gpio": 0xA0010000}
        self.modules = ["axi_dma_0", "cnn_reset_gpio", "cnn_stream_reset", "zcu102_cnn_mnist_axis_0"]
        if camera:
            self.reports += tuple(f"reports/{name}_routed.rpt" for name in ("io", "cdc", "route_status"))
            self.addresses["cam_gpio"] = 0xA0020000
            self.modules += ["cam_gpio", "ov7670_0"]


def sha256(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def check_camera_routing(reports):
    """Prevent a new release with the prototype's incompatible J87 wiring."""
    expected = {f"cam_d[{i}]": (pin, "INPUT")
                for i, pin in enumerate("A20 B20 A22 A21 B21 C21 C22 D21".split())}
    expected.update({
        "cam_pclk": ("D20", "INPUT"), "cam_sccb_scl_io": ("F20", "BIDIR"),
        "cam_href": ("E20", "INPUT"), "cam_sccb_sda_io": ("G20", "BIDIR"),
        "cam_vsync": ("D22", "INPUT"), "cam_reset_n": ("J20", "OUTPUT"),
        "cam_xclk": ("E22", "OUTPUT"), "cam_pwdn": ("J19", "OUTPUT"),
    })
    found = {}
    for line in (reports / "io_routed.rpt").read_text().splitlines():
        fields = [item.strip() for item in line.split("|")]
        if len(fields) >= 8 and fields[2].startswith("cam_"):
            if fields[6:8] != ["LVCMOS33", "47"]:
                raise RuntimeError(f"Banco ou padrao de E/S incorreto: {fields[2]}")
            found[fields[2]] = (fields[1], fields[5])
    if found != expected:
        raise RuntimeError("A pinagem roteada difere da folha de bancada da V0.1.")
    route = (reports / "route_status_routed.rpt").read_text()
    if not re.search(r"nets with routing errors\.+\s*:\s*0\s*:", route):
        raise RuntimeError("Roteamento da camera com erros ou sem relatorio valido.")


def inspect_hardware(output, product):
    xsa = output / product.xsa
    reports = output / "reports"
    if product.camera:
        check_camera_routing(reports)
    timing = (reports / "timing_routed.rpt").read_text()
    lines = timing.splitlines()
    row = next(i for i, line in enumerate(lines) if line.strip().startswith("WNS(ns)"))
    values = lines[row + 2].split()
    timing_ns = dict(zip(("setup_wns", "hold_whs", "pulse_width_wpws"),
                         (float(values[0]), float(values[4]), float(values[8]))))
    if min(timing_ns.values()) < 0:
        raise RuntimeError("Timing roteado nao atendido; entrega interrompida.")
    drc = (reports / "drc_routed.rpt").read_text()
    if re.search(r"\|\s*Error\s*\|", drc) or "Black Box Instances" in drc:
        raise RuntimeError("DRC roteado com erros ou black boxes.")
    check_timing = (reports / "check_timing_routed.rpt").read_text()
    if not re.search(r"unconstrained_internal_endpoints\s*\(0\)", check_timing):
        raise RuntimeError("Existem endpoints internos sem restricao.")
    with zipfile.ZipFile(xsa) as archive:
        if archive.testzip() is not None:
            raise RuntimeError("XSA corrompido.")
        if [name for name in archive.namelist() if name.endswith(".bit")] != [product.bit]:
            raise RuntimeError(f"Esperado um unico bitstream no XSA: {product.bit}")
        xsa_info = ET.fromstring(archive.read("xsa.xml"))
        if (xsa_info.find("./GenAppInfo").get("Version") != "2024.2"
                or xsa_info.find("./DSA/Board").get("Part") != "xczu9eg-ffvb1156-2-e"
                or xsa_info.find("./DSA").get("BoardId") != "zcu102"):
            raise RuntimeError("Esperado XSA da ZCU102 exportado no Vivado 2024.2.")
        hwh_data = archive.read(HWH)
        embedded = {name: hashlib.sha256(archive.read(name)).hexdigest() for name in (product.bit, HWH)}
        root = ET.fromstring(hwh_data)
    modules = {m.get("INSTANCE"): m for m in root.findall(".//MODULE")}
    if "camera_dma" in modules or ("cam_gpio" in modules) != product.camera:
        raise RuntimeError("O XSA pertence a outra variante.")
    if product.camera:
        required = {
            "cam_gpio": {"C_IS_DUAL": "1", "C_GPIO_WIDTH": "32", "C_GPIO2_WIDTH": "32",
                         "C_ALL_INPUTS_2": "1", "C_ALL_OUTPUTS": "1", "C_DOUT_DEFAULT": "0x00280704"},
            "axis_data_fifo_1": {"FIFO_DEPTH": "2048"},
            "ov7670_0": {"XCLK_HALF_CYCLES": "4"},
        }
        for block, settings in required.items():
            if block not in modules:
                raise RuntimeError(f"Bloco ausente no XSA: {block}")
            parameters = {p.get("NAME"): p.get("VALUE")
                          for p in modules[block].findall("./PARAMETERS/PARAMETER")}
            for key, value in settings.items():
                if parameters.get(key) != value:
                    raise RuntimeError(f"Parametro inesperado de {block}: {key}")
        ports = {p.get("NAME") for p in root.findall(".//EXTERNALPORTS/PORT")}
        expected = {"cam_d", "cam_href", "cam_vsync", "cam_xclk", "cam_pclk", "cam_reset_n", "cam_pwdn"}
        expected.update(f"cam_sccb_{pin}_{suffix}" for pin in ("sda", "scl") for suffix in "iot")
        if expected - ports:
            raise RuntimeError(f"Portas da camera ausentes: {sorted(expected - ports)}")
    for name in product.modules:
        if name not in modules:
            raise RuntimeError(f"Bloco ausente no XSA: {name}")
    parameters = {p.get("NAME"): p.get("VALUE")
                  for p in modules["axi_dma_0"].findall("./PARAMETERS/PARAMETER")}
    expected_dma = {"C_INCLUDE_SG": "0", "C_M_AXIS_MM2S_TDATA_WIDTH": "8",
                    "C_S_AXIS_S2MM_TDATA_WIDTH": "8", "C_M_AXI_MM2S_ADDR_WIDTH": "32",
                    "C_M_AXI_S2MM_ADDR_WIDTH": "32"}
    for name, expected in expected_dma.items():
        if parameters.get(name) != expected:
            raise RuntimeError(f"Configuracao inesperada do DMA: {name}")
    addresses = {m.get("INSTANCE"): int(m.get("BASEVALUE"), 16)
                 for m in root.findall(".//MEMRANGE") if m.get("INSTANCE") in product.addresses}
    if addresses != product.addresses:
        raise RuntimeError(f"Mapa de enderecos inesperado: {addresses}")

    return timing_ns, embedded


def write_release(build, release, weights, product):
    timing_ns, embedded = inspect_hardware(build, product)
    for member, local_name in ((product.bit, product.bit), (HWH, product.hwh)):
        if sha256(build / local_name) != embedded[member]:
            raise RuntimeError(f"{local_name} difere do arquivo contido no XSA.")
    # Read all required build files before updating an existing release.
    reports = {}
    for name in product.reports:
        lines = (build / name).read_text().splitlines()
        reports[name] = "\n".join(
            line.split(" -file ", 1)[0].rstrip() if re.match(r"^\|\s*Command\s*:", line)
            else line.rstrip()
            for line in lines if not re.match(r"^\|\s*Host\s*:", line)
        ).rstrip() + "\n"
    manifest = {
        "schema": 2,
        "board": "ZCU102",
        "part": "xczu9eg-ffvb1156-2-e",
        "vivado": "2024.2",
        "petalinux": "2024.2",
        "input": {"bytes": 784, "shape": [28, 28], "dtype": "uint8", "order": "row-major", "background": 0},
        "output": {"bytes": 1, "classes": [0, 9]},
        "dma": {"mode": "simple", "address_bits": 32, "allocation_mask_bits": 32,
                "register_base": "0xA0000000", "arm_receive_before_send": True},
        "stream_reset": {"register_base": "0xA0010000", "gpio_bit": 0, "active_low": True,
                         "resets": ["cnn", "input_fifo", "output_fifo"]},
        "routed_timing_ns": timing_ns,
        "validation": {"routed_drc_errors": 0, "black_boxes": 0,
                       "unconstrained_internal_endpoints": 0,
                       "petalinux_image_build": "pending",
                       "physical_board_test": "pending"},
        "weights_sha256": weights,
        "files_sha256": {product.xsa: sha256(build / product.xsa)},
        "embedded_files_sha256": embedded,
        "board_commands": ["cnn-mnist-test --self-test", "systemctl enable --now cnn-mnist-web.service"],
        "web_port": 8080,
    }
    if product.camera:
        manifest["variant"] = "v0.1"
        manifest["stream_reset"]["resets"].append("camera_stream")
        manifest["camera"] = {"sensor": "OV7670", "register_base": "0xA0020000", "packet_bytes": 785,
                              "input_format": "VGA YUYV", "id": "0x76", "status_offset": "0x08",
                              "pixel_bytes": 784, "class_offset": 784, "low_contrast_mask": "0x80",
                              "connectors": ["J55", "J87"], "physical_camera_test": "pending"}
        manifest["board_commands"][1:1] = ["cnn-mnist-test --camera-status", "cnn-mnist-test --camera"]
    (release / "reports").mkdir(parents=True, exist_ok=True)
    shutil.copy2(build / product.xsa, release / product.xsa)
    for name, contents in reports.items():
        (release / name).write_text(contents)
    (release / "manifest.json").write_text(json.dumps(manifest, indent=2) + "\n")
    (release / "SHA256SUMS").write_text("\n".join(checksums(release, product)) + "\n")


def checksums(release, product):
    files = (product.xsa, "manifest.json", *product.reports)
    return [f"{sha256(release / name)}  {name}" for name in sorted(files)]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--from-build", action="store_true",
                        help="Atualiza o XSA publicado com o resultado local do Vivado.")
    parser.add_argument("--ov7670", action="store_true",
                        help="Usa o hardware com camera, em releases/ov7670.")
    args = parser.parse_args()
    product = Product(args.ov7670)
    source = Path(__file__).resolve().parent
    hw = source.parents[2] / "hw/v0"
    release = hw / product.release
    weights = {p.name: sha256(p) for p in sorted((hw / "src/rtl/cnn_mnist").glob("*.mem"))}
    if len(weights) != 16:
        raise RuntimeError("Esperados 16 arquivos de pesos e vieses.")
    if args.from_build:
        write_release(hw / product.build, release, weights, product)
    elif not (release / product.xsa).is_file():
        raise RuntimeError(f"{product.xsa} ainda nao foi gerado; execute o Tcl no Vivado e use --from-build.")

    if sorted((release / "SHA256SUMS").read_text().splitlines()) != sorted(checksums(release, product)):
        raise RuntimeError("SHA256SUMS nao confere.")
    manifest = json.loads((release / "manifest.json").read_text())
    timing_ns, embedded = inspect_hardware(release, product)
    if (manifest["weights_sha256"] != weights or manifest["routed_timing_ns"] != timing_ns
            or manifest["embedded_files_sha256"] != embedded
            or manifest["files_sha256"][product.xsa] != sha256(release / product.xsa)):
        raise RuntimeError("O manifesto diverge dos pesos, do XSA ou dos relatorios.")
    print(json.dumps({"xsa": str(release / product.xsa), "sha256": manifest["files_sha256"][product.xsa],
                      "timing_ns": timing_ns}, indent=2))


if __name__ == "__main__":
    main()

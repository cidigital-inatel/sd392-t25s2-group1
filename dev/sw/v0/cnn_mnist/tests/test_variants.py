"""Host-side checks of the two handoffs, without changing a PetaLinux project."""
import importlib.util
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

SW = Path(__file__).resolve().parents[1]
HW = SW.parents[2] / 'hw/v0'
BUILD = SW / 'scripts/build_petalinux.sh'


class VariantTests(unittest.TestCase):
    def test_reject_reversed_camera_clocks(self):
        spec = importlib.util.spec_from_file_location('release_hardware', SW / 'release_hardware.py')
        release = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(release)
        src = HW / 'releases/ov7670/reports'
        release.check_camera_routing(src)
        with tempfile.TemporaryDirectory() as tmp:
            reports = Path(tmp)
            io = (src / 'io_routed.rpt').read_text()
            io = io.replace('cam_pclk', 'tmp_clk').replace('cam_xclk', 'cam_pclk')
            (reports / 'io_routed.rpt').write_text(io.replace('tmp_clk', 'cam_xclk'))
            with self.assertRaisesRegex(RuntimeError, 'pinagem'):
                release.check_camera_routing(reports)

    def test_base_and_camera_build_plans(self):
        with tempfile.TemporaryDirectory() as tmp:
            project = Path(tmp) / 'test'
            for args, product in [([], 'zcu102_cnn_mnist'), (['--ov7670'], 'zcu102_cnn_ov7670')]:
                plan = subprocess.check_output(
                    ['bash', str(BUILD), *args, '--dry-run', '--project', str(project)], text=True)
                self.assertIn('/' + product + '.xsa', plan)
                self.assertIn('--fpga images/linux/' + product + '.bit', plan)
                self.assertIn('install_in_petalinux.sh ' + ' '.join(args + [str(project)]), plan)
                self.assertFalse(project.exists())

    def test_reject_existing_project_with_different_hardware(self):
        with tempfile.TemporaryDirectory() as tmp:
            project = Path(tmp)
            config = project / 'project-spec/configs/config'
            config.parent.mkdir(parents=True)
            config.write_text('CONFIG_EXISTING=y\n')
            imported = project / 'project-spec/hw-description/system.xsa'
            imported.parent.mkdir()
            shutil.copyfile(HW / 'releases/zcu102_cnn_mnist.xsa', imported)
            result = subprocess.run(['bash', str(BUILD), '--ov7670', '--dry-run',
                                     '--project', tmp], capture_output=True, text=True)
            self.assertNotEqual(result.returncode, 0)
            self.assertIn('XSA diferente', result.stderr)
            self.assertEqual(config.read_text(), 'CONFIG_EXISTING=y\n')

            meta = project / 'project-spec/meta-user'
            meta.mkdir()
            result = subprocess.run(['bash', str(SW / 'install_in_petalinux.sh'), '--ov7670', tmp],
                                    capture_output=True, text=True)
            self.assertNotEqual(result.returncode, 0)
            self.assertIn('XSA diferente', result.stderr)
            self.assertFalse(list(meta.iterdir()))

    @unittest.skipUnless(shutil.which('dtc'), 'dtc unavailable')
    def test_camera_overlay_on_minimal_device_tree(self):
        # The labels and addresses model the generated PL tree, not the entire OS.
        with tempfile.TemporaryDirectory() as tmp:
            src = Path(tmp) / 'test.dts'
            src.write_text('''/dts-v1/;
/ {
    #address-cells = <2>;
    #size-cells = <2>;
    axi_dma_0: dma@a0000000 { reg = <0 0xa0000000 0 0x10000>; };
    cnn_reset_gpio: gpio@a0010000 { reg = <0 0xa0010000 0 0x10000>; };
    cam_gpio: gpio@a0020000 { reg = <0 0xa0020000 0 0x10000>; };
};
/include/ "cnn-mnist.dtsi"
/include/ "cnn-mnist-ov7670.dtsi"
''')
            dtb = Path(tmp) / 'test.dtb'
            subprocess.run(['dtc', '-i', str(SW / 'petalinux'), '-I', 'dts', '-O', 'dtb',
                            '-o', str(dtb), str(src)], check=True)
            text = subprocess.check_output(['dtc', '-I', 'dtb', '-O', 'dts', str(dtb)], text=True)
            self.assertIn('cidigital,camera = <', text)
            self.assertIn('status = "disabled"', text)
            self.assertIn('compatible = "cidigital,cnn-mnist-dma-1.0"', text)

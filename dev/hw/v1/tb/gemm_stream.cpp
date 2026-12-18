// Binary stdin/stdout harness for npu_gemm16, on a little-endian host.
// Input is the exact AXI stream, including the driver's header.
#include <cstdint>
#include <cstdio>
#include <vector>
#include "Vnpu_gemm16.h"

int main() {
    Vnpu_gemm16 dut;
    unsigned long long total_cycles = 0;
    auto edge = [&]() {
        dut.clk = 1; dut.eval();
        dut.clk = 0; dut.eval();
    };
    dut.resetn = 0;
    dut.valid = 0; dut.out_ready = 1; dut.keep = 255;
    edge();
    dut.resetn = 1;
    uint64_t header;
    while (std::fread(&header, sizeof(header), 1, stdin) == 1) {
        unsigned k = header & 65535, m = (header >> 16) & 65535, n = (header >> 32) & 65535;
        if (header >> 48 != 0x474d || !k || !m || !n || k > 4096 || m*k > 8192 ||
            n*k > 8192 || m*n > 256) return 2;
        std::vector<uint64_t> input(1 + 2*k*(m+n));
        input[0] = header;
        if (std::fread(&input[1], 8, input.size()-1, stdin) != input.size()-1) return 3;
        std::vector<uint32_t> output(1 + m*n*256);
        unsigned sent = 0, received = 0, cycles = 0;
        while (received < output.size()) {
            if (++cycles > 4194304) return 4;
            dut.valid = sent < input.size();
            dut.last = sent+1 == input.size();
            dut.din = dut.valid ? input[sent] : 0;
            dut.eval();
            if (dut.valid && dut.ready) ++sent;
            if (dut.out_valid) {
                output[received++] = dut.dout;
                if (dut.out_last != (received == output.size())) return 5;
            }
            edge();
        }
        if (sent != input.size() || output.front() != 0) return 6;
        if (std::fwrite(output.data(), 4, output.size(), stdout) != output.size()) return 7;
        std::fflush(stdout);
        total_cycles += cycles;
    }
    dut.final();
    std::fprintf(stderr, "AXIS cycles without stalls: %llu\n", total_cycles);
    return std::ferror(stdin) ? 8 : 0;
}

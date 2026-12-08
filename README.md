<div align="center">
  <h1>yolo26n</h1>
  <p><strong>YOLO26n INT4/INT8 Streaming HDL Inference Engine</strong></p>
  <p>Part of the OpenXiRang hardware ecosystem · Managed by XiRang</p>
</div>

<hr>

<h3>Overview</h3>
<p>Implements a Python INT4/INT8 quantizer, host detection decoder, and parameterized SystemVerilog streaming Conv2D+SiLU inference core supporting single/dual-port SRAM pipelines and ROM or runtime-writable weight storage.</p>

<h3>Usage</h3>
<ul>
  <li><code>bash htest/verify.sh build/verify</code></li>
  <li><code>ran test yolo26n</code></li>
</ul>

<h3>License</h3>
<p>Licensed under <code>MIT OR Apache-2.0 OR MulanPSL-2.0</code>. Contributions are licensed under all three terms.</p>

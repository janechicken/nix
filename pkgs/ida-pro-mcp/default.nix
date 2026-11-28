{
  lib,
  python3,
  fetchFromGitHub,
  idapro,
  tomli-w,
}:
# ida-pro-mcp — MCP bridge for IDA Pro (https://github.com/mrexodia/ida-pro-mcp).
# Console scripts installed by upstream's pyproject.toml:
#   ida-pro-mcp       — stdio/HTTP proxy to a running IDA GUI (Edit → Plugins → MCP)
#   idalib-mcp        — headless supervisor over idalib workers (`--stdio --max-workers`)
#   ida-mcp-test      — test harness
#   ida-mcp-trace-dump — trace dumper
# IDA itself is NOT packaged here — it is proprietary, install it out-of-band
# and point the `ida-pro` wrapper (or IDADIR) at it.
python3.pkgs.buildPythonApplication {
  pname = "ida-pro-mcp";
  version = "2.0.0";
  pyproject = true;

  src = fetchFromGitHub {
    owner = "mrexodia";
    repo = "ida-pro-mcp";
    rev = "c133c3853faa111a9b00ee615c013b720d0c4acd";
    hash = "sha256-xyRh6rWewdMMNQFAcet47mIxEf3pFFxt/EfZoCeZcqM=";
  };

  # Exactly upstream's [project].dependencies. `mcp` is NOT a runtime dep in
  # 2.x: the MCP transport is vendored (ida_pro_mcp/ida_mcp/zeromcp) and the
  # `mcp` package is only used by the dev/test group.
  dependencies = [
    idapro
    tomli-w
  ];
  build-system = [ python3.pkgs.setuptools ];

  # idalib-mcp spawns `sys.executable -m ida_pro_mcp.idalib_server` workers, so
  # the wrapper interpreter must be the one that has idapro installed.
  # ida_mcp itself imports idaapi and cannot be imported outside IDA, so only
  # the entry-point modules are checked here.
  pythonImportsCheck = [
    "ida_pro_mcp"
    "ida_pro_mcp.idalib_supervisor"
    "ida_pro_mcp.server"
  ];

  meta = {
    description = "MCP server for IDA Pro (vibe reversing)";
    homepage = "https://github.com/mrexodia/ida-pro-mcp";
    license = lib.licenses.mit;
    platforms = [
      "x86_64-linux"
      "aarch64-linux"
    ];
    maintainers = [ ];
  };
}

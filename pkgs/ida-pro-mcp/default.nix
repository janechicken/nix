{
  lib,
  python3,
  fetchFromGitHub,
  makeWrapper,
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

  nativeBuildInputs = [ makeWrapper ];

  # REA pages through `list_funcs` / `find_regex` (hundreds of RPC calls per
  # IDB), and both handlers rebuilt their full result set on every call:
  # `list_funcs` ran get_function() over every function in the database before
  # slicing one page, `find_regex` ran regex.search() over every cached string
  # just to skip `offset` matches. The patch answers match-all queries from
  # IDA's indexed function list / the string cache directly (O(page)) and only
  # falls back to the full scan when a filter/regex is actually present.
  #
  # `survey_binary(detail_level="minimal")` is REA's whole-binary inventory call
  # and only needs counts + the segment layout, yet it still ran both full-image
  # scans of the standard path: `_get_strings_cache()` (ASCII+UTF-16 re-scan of
  # the whole image, every string materialized in Python, only to be reduced to
  # `len()`) and `list(idautils.Functions())` + `_build_statistics()` (one
  # `idc.get_name()`/`idaapi.get_func()` per function). On an 18 MB Byfron-packed
  # PE the 15.7 MB `.byfron` section alone pushed that past the tool timeout.
  # The patch answers the minimal survey from IDA's existing indexes instead
  # (`ida_funcs.get_func_qty()`, `ida_strlist.get_strlist_qty()`), leaving the
  # `standard` path untouched.
  patches = [
    ./paginate-fast-path.patch
    ./survey-minimal-fast-path.patch
  ];

  # Every tool result is serialized and rejected when it exceeds
  # OUTPUT_LIMIT_MAX_CHARS (50 KB upstream), which is far too small for the
  # bulk listings REA's provider pages through (`list_strings`,
  # `find_regex`, xref dumps): hitting it is a fatal MCP error, not a partial
  # answer. Raise the default to 10 MB and keep it operator-tunable.
  postPatch = ''
    substituteInPlace src/ida_pro_mcp/ida_mcp/rpc.py \
      --replace-fail \
        'OUTPUT_LIMIT_MAX_CHARS = 50000' \
        'OUTPUT_LIMIT_MAX_CHARS = int(os.environ.get("IDA_MCP_OUTPUT_LIMIT_MAX_CHARS", "10485760"))'
  '';

  # idalib-mcp spawns one worker per database as
  # `sys.executable -m ida_pro_mcp.idalib_server`. nixpkgs' entry-point
  # wrapper injects the package's site-packages only into the *parent*
  # process (site.addsitedir in the script preamble), so the child — a bare
  # python3 with no entry script — starts with an empty sys.path and cannot
  # import ida_pro_mcp, idapro or tomli_w. Export PYTHONPATH so the whole
  # process tree inherits it; `$out` (rather than a self-reference) supplies
  # this package's own site-packages.
  postFixup =
    let
      pythonPath = python3.pkgs.makePythonPath [
        idapro
        tomli-w
      ];
    in
    ''
      for prog in idalib-mcp ida-pro-mcp ida-mcp-test ida-mcp-trace-dump; do
        wrapProgram $out/bin/$prog \
          --prefix PYTHONPATH : "$out/${python3.sitePackages}:${pythonPath}"
      done
    '';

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

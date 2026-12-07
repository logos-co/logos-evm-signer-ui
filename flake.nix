{
  description = "Logos signer UI — the only surface that renders what is to be signed and takes the vault password.";

  inputs = {
    logos-module-builder.url = "github:logos-co/logos-module-builder";
    # The only REQUIRED module dependency, deliberately: this plugin cannot ask
    # anyone what an intent MEANS — it renders the lines the signer manager
    # authored, and section 3 is decoded from those very lines by a linked-in
    # library.
    signer_manager_module = {
      url = "github:logos-co/logos-signer-manager-module";
      # Without the follows it drags its own module-builder, and a skewed generated
      # ABI segfaults the module inside provider init.
      inputs.logos-module-builder.follows = "logos-module-builder";
    };

    # OPTIONAL, and the one thing this plugin does ask another module. It can name
    # the address being signed to and give its decimals — a NAME, never a check of
    # the code, kept out of the tiers below and labelled with the list that
    # answered. Absent is a normal state: the sheet is then exactly what it was.
    token_list_module = {
      url = "github:logos-co/logos-evm-token-list-module";
      inputs.logos-module-builder.follows = "logos-module-builder";
    };

    # Offline calldata decoding, linked in as a static archive. A library, not a
    # module: nothing is asked of the network, so the TIERS the human reads still
    # depend on this plugin alone.
    logos-tx-decoder = {
      url = "github:logos-co/logos-tx-decoder";
      # It builds the archive against logos-module-builder.inputs.nixpkgs; without the
      # follows that is a SECOND nixpkgs, and the .a is linked into this plugin.
      inputs.logos-module-builder.follows = "logos-module-builder";
    };

    # contracts/intents.lidl, for the backend's modules().bind_intents(): the file only,
    # so nothing of intents_module is built or bundled.
    logos-intents-module = {
      url = "github:logos-co/logos-intents-module";
      inputs.logos-module-builder.follows = "logos-module-builder";
    };

    # tests/intents-module.mjs only: a signer that waits for its button like a device, beside
    # the manager, so a request can be left signing.
    mock_device_signer = {
      url = "github:logos-co/logos-signer-manager-module?dir=doctests/mock-device";
      inputs.logos-module-builder.follows = "logos-module-builder";
    };
  };

  outputs = inputs@{ logos-module-builder, logos-intents-module, ... }:
    let
      app = logos-module-builder.lib.mkLogosQmlModule {
        src = ./.;
        configFile = ./metadata.json;
        flakeInputs = inputs;

        # A STATIC archive, deliberately. The builder copies every *.so/*.dylib an
        # external library ships into the plugin's lib/, and ui-host then tries to
        # load each file there as a Qt plugin — that is what broke
        # package_manager_ui. A .a is linked in and copied nowhere.
        externalLibInputs = {
          logos_tx_decoder = {
            input = inputs.logos-tx-decoder;
            packages.default = "logos_tx_decoder";
          };
        };
      };

      # tests/intents-module.mjs: an app whose backend asks for this app's intents through
      # intents_module, and sets up the wallet and the request they name. ui-tests open it
      # beside this app, every request opened at once.
      probe = logos-module-builder.lib.mkLogosQmlModule {
        src = ./tests/fixtures/intent-probe;
        configFile = ./tests/fixtures/intent-probe/metadata.json;
        flakeInputs = {
          inherit logos-module-builder logos-intents-module;
          inherit (inputs) signer_manager_module mock_device_signer;
          # The keystore the manager is built against.
          inherit (inputs.signer_manager_module.inputs) keystore_module;
        };
      };

      pkgsFor = system: logos-module-builder.inputs.nixpkgs.legacyPackages.${system};

      # The backend module takes intents_module's deliveries (the glue refuses them all while
      # EvmSignerUiBackend has no deliver()), and its own metadata.json, which intents_module
      # reads, provides both intents.
      intentProvider = system:
        let
          pkgs = pkgsFor system;
          lm = logos-module-builder.inputs.logos-module.packages.${system}.default;
          built = app.packages.${system}.default;
          ext = if pkgs.stdenv.hostPlatform.isDarwin then "dylib" else "so";
        in pkgs.runCommand "evm-signer-ui-intent-provider" { nativeBuildInputs = [ pkgs.jq lm ]; } ''
          set -euo pipefail
          plugin=${built}/lib/evm_signer_ui_backend_plugin.${ext}
          methods=$(lm methods "$plugin" --json | jq -c '[.[].name]')
          test "$methods" = '["view_endpoint","deliver"]' \
            || { echo "FAIL: the backend module's methods are $methods"; exit 1; }
          if grep -aq "has no QString deliver" "$plugin"; then
            echo "FAIL: EvmSignerUiBackend has no deliver(), so every delivery is refused"; exit 1
          fi
          echo "PASS: the backend module hands deliveries to EvmSignerUiBackend::deliver()"
          for intent in wallets.unlock evm.signing.approve; do
            jq -e --arg i "$intent" '.provides | any(.intent == $i)' \
              ${built}/lib/evm_signer_ui_backend/metadata.json > /dev/null \
              || { echo "FAIL: the backend's metadata.json does not provide $intent"; exit 1; }
            echo "PASS: the backend's metadata.json provides $intent"
          done
          touch $out
        '';
    in
    app // {
      packages = builtins.mapAttrs (system: packages:
        if system == "x86_64-windows" then packages
        else packages // { intent-probe = probe.packages.${system}.install; }) app.packages;
      apps = builtins.mapAttrs (system: apps:
        if system == "x86_64-windows" || !(apps ? ui-tests) then apps else apps // {
          ui-tests = {
            type = "app";
            # The manager's flake doesn't say it needs the keystore, so the launcher installs
            # neither it nor the probe's mock device unless told.
            program = toString ((pkgsFor system).writeShellScript "run-logos-ui-tests-with-intent-probe" ''
              exec ${apps.ui-tests.program} --module ${probe.packages.${system}.install} --intents-attention immediate \
                --dep-package keystore_module=${inputs.signer_manager_module.inputs.keystore_module.packages.${system}.lgx} \
                --dep-package mock_device_signer=${inputs.mock_device_signer.packages.${system}.lgx} "$@"
            '');
          };
        }) app.apps;
      checks = builtins.mapAttrs (system: checks:
        if system == "x86_64-windows" then checks
        else checks // { intent-provider = intentProvider system; }) app.checks;
    };
}

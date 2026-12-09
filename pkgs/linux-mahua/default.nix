{
  lib,
  buildLinux,
  fetchurl,
  ...
}@args:

buildLinux (
  args
  // {
    version = "7.4.0-rc3";
    modDirVersion = "7.4.0-rc3";
    extraMeta.branch = "7.4";

    # Upstream torvalds/linux 7.4-rc3 base commit verified on Lenovo Yoga Slim 7 14Q8Y11
    src = fetchurl {
      url = "https://github.com/torvalds/linux/archive/7b7fe306dd86b5342d3be8a3f1cbf3bb1ebf280f.tar.gz";
      hash = "sha256-5IlZflCVJs2MeDCts4ZvxWWKCVXc6Ll/rKZfPwuSogA=";
    };

    kernelPatches = (args.kernelPatches or [ ]) ++ [
      {
        name = "clk-qcom-gcc-glymur-critical-clocks";
        patch = ./patches/0001-clk-qcom-gcc-glymur-Mark-GCC-AV1E-AHB-and-XO-clocks-.patch;
      }
      {
        name = "clk-qcom-gcc-pcie-pipe-force-mem-core";
        patch = ./patches/0002-clk-qcom-gcc-Set-FORCE_MEM_CORE_ON-FORCE_PERIPH_CORE.patch;
      }
      {
        name = "dts-qcom-glymur-adsp-remote-heap-no-map";
        patch = ./patches/0003-arm64-dts-qcom-glymur-Make-the-ADSP-remote-heap-no-m.patch;
      }
      {
        name = "dts-qcom-glymur-cdsp-fastrpc-cb-reg";
        patch = ./patches/0004-arm64-dts-qcom-glymur-Fix-fastrpc-compute-cb-reg-val.patch;
      }
      {
        name = "soc-qcom-cmd-db-probe-race";
        patch = ./patches/0005-soc-qcom-cmd-db-Fix-probe-race-with-possible-ERR_PTR.patch;
      }
      {
        name = "soc-qcom-pmic-glink-altmode-uaf";
        patch = ./patches/0006-soc-qcom-pmic_glink_altmode-Fix-use-after-free-of-wo.patch;
      }
      {
        name = "dts-qcom-mahua-gpu-gmu";
        patch = ./patches/0007-arm64-dts-qcom-mahua-Support-GPU-and-GMU.patch;
      }
      {
        name = "dts-qcom-mahua-lenovo-yoga-slim7-14q8y11";
        patch = ./patches/0008-arm64-dts-qcom-mahua-lenovo-yoga-slim7-14q8y11.patch;
      }
      {
        name = "phy-qcom-edp-split-power-on-by-version";
        patch = ./patches/0009-phy-qcom-edp-split-power-on-by-version.patch;
      }
      {
        name = "phy-qcom-edp-update-v8-power-on-sequence";
        patch = ./patches/0010-phy-qcom-edp-update-v8-power-on-sequence.patch;
      }
      {
        name = "drm-dp-skip-redundant-backlight-mode-write";
        patch = ./patches/0011-drm-dp-skip-redundant-backlight-mode-write.patch;
      }
      {
        name = "dts-qcom-add-kalambo-soc";
        patch = ./patches/0012-arm64-dts-qcom-Add-Kalambo-SoC.patch;
      }
      {
        name = "drm-msm-a8xx-speedbin-193-x2-45";
        patch = ./patches/0013-drm-msm-a8xx-add-speedbin-193-for-adreno-x2-45.patch;
      }
      {
        name = "phy-qcom-eusb2-repeater-fix-smb-power-leakage";
        patch = ./patches/0014-phy-qcom-eusb2-repeater-fix-smb-power-leakage.patch;
      }
      {
        name = "mfd-qcom-pm8008-irq-less-pm8010";
        patch = ./patches/0015-mfd-qcom-pm8008-support-irq-less-pm8010.patch;
      }
      {
        name = "firmware-qcom-scm-allow-qseecom-lenovo-yoga-slim7-14q8y11";
        patch = ./patches/0016-firmware-qcom-scm-allow-qseecom-on-lenovo-yoga-slim7-14q8y11.patch;
      }
      {
        name = "dts-qcom-mahua-lenovo-yoga-slim7-14q8y11-uefi-rtc-info";
        patch = ./patches/0017-arm64-dts-qcom-mahua-14q8y11-use-uefi-rtc-info.patch;
      }
      {
        name = "rtc-pm8xxx-handle-missing-uefi-rtc-info-variable";
        patch = ./patches/0018-rtc-pm8xxx-handle-missing-uefi-rtc-info-variable.patch;
      }
    ];

    # Allow 7.4-rc3 Kconfig differences against nixpkgs common-config.nix
    ignoreConfigErrors = true;

    structuredExtraConfig = with lib.kernel; {
      # Core Snapdragon X2 Plus (Mahua / Kalambo / Glymur) SoC
      ARCH_QCOM = yes;
      CLK_GLYMUR_GCC = yes;
      CLK_GLYMUR_TCSRCC = yes;
      CLK_GLYMUR_DISPCC = yes;
      CLK_GLYMUR_GPUCC = yes;
      PINCTRL_GLYMUR = yes;
      PINCTRL_QCOM_SPMI_PMIC = yes;
      PINCTRL_LPASS_LPI = module;
      PINCTRL_SM8650_LPASS_LPI = module;
      INTERCONNECT_QCOM_GLYMUR = yes;
      QCOM_RPMH = yes;
      QCOM_RPMHPD = yes;
      QCOM_CLK_RPMH = yes;
      REGULATOR_QCOM_RPMH = yes;
      QCOM_PDC = yes;
      RESET_QCOM_PDC = yes;
      QCOM_AOSS_QMP = yes;
      QCOM_CPUCP_MBOX = yes;
      ARM_SCMI_PROTOCOL = yes;
      ARM_SCMI_TRANSPORT_MAILBOX = yes;
      ARM_SCMI_PERF_DOMAIN = yes;
      ARM_SCMI_CPUFREQ = yes;
      SPMI_MSM_PMIC_ARB = yes;
      MFD_SPMI_PMIC = yes;
      QCOM_GPI_DMA = yes;
      QCOM_TSENS = yes;
      QCOM_LMH = yes;
      NVMEM_QCOM_QFPROM = yes;
      ARM_QCOM_CPUFREQ_NVMEM = yes;

      # PCIe5 NVMe + USB-C + eDP v8 PHY
      PCIE_QCOM = yes;
      PHY_QCOM_QMP = yes;
      PHY_QCOM_QMP_PCIE = yes;
      PHY_QCOM_QMP_PCIE_MULTIPHY = yes;
      PHY_QCOM_QMP_COMBO = module;
      PHY_QCOM_QMP_USB = yes;
      PHY_QCOM_USB_SNPS_FEMTO_V2 = yes;
      PHY_QCOM_M31_EUSB = yes;
      PHY_QCOM_EUSB2_REPEATER = yes;
      PHY_QCOM_EDP = yes;

      # Display (Samsung ATNA40CT03-0 OLED via atna33xc20) & Adreno X2-45 GPU.
      # Patch 0011 skips redundant DPCD 0x721 mode writes so dp_aux_backlight
      # dims smoothly across 0..2047 without blanking the ATNA40CT03-0 TCON.
      EFI_EARLYCON = yes;
      SYSFB_SIMPLEFB = yes;
      DRM = yes;
      DRM_FBDEV_EMULATION = yes;
      BACKLIGHT_CLASS_DEVICE = yes;
      DRM_DISPLAY_DP_AUX_CHARDEV = yes;
      DRM_MSM = module;
      DRM_MSM_DPU = yes;
      DRM_MSM_DP = yes;
      DRM_PANEL_EDP = module;
      DRM_PANEL_SAMSUNG_ATNA33XC20 = module;
      FONTS = yes;
      FONT_8x16 = yes;
      FONT_TER16x32 = yes;
      EXFAT_FS = yes;
      # ramoops backend for the 0x94000000 reservation in
      # hosts/yogabook/dt/ramoops-overlay.dts: PSTORE_CONSOLE keeps the rolling
      # kernel console (`pm_debug_messages`) and PSTORE_PMSG exposes
      # `/dev/pmsg0`; both are persistent across warm resets via
      # /sys/fs/pstore/.
      PSTORE_RAM = yes;
      PSTORE_CONSOLE = yes;
      PSTORE_PMSG = yes;

      # I2C HID keyboard/touchpad/touchscreen
      I2C_QCOM_GENI = yes;
      I2C_HID_OF = module;
      I2C_HID_OF_ELAN = module;
      I2C_HID_OF_GOODIX = module;
      HID_MULTITOUCH = module;
      KEYBOARD_GPIO = yes;

      # WiFi 7 + Bluetooth (WCN7850)
      POWER_SEQUENCING_QCOM_WCN = module;
      ATH12K = module;
      QRTR_MHI = module;
      BT_HCIUART = module;
      BT_HCIUART_QCA = yes;

      # RemoteProc (ADSP/CDSP/SOCCP), In-kernel PD Mapper (for ADSP audio_pd), Battery, Type-C UCSI
      QRTR = yes;
      QRTR_SMD = yes;
      QCOM_QMI_HELPERS = yes;
      QCOM_PD_MAPPER = yes;
      QCOM_Q6V5_PAS = module;
      QCOM_PMIC_GLINK = module;
      TYPEC = module;
      TYPEC_UCSI = module;
      UCSI_PMIC_GLINK = module;
      BATTERY_QCOM_BATTMGR = module;

      # Audio (WSA8845 SoundWire + QDSP6 Audioreach)
      SOUNDWIRE = module;
      SOUNDWIRE_QCOM = module;
      SND_SOC_X1E80100 = module;
      SND_SOC_WSA884X = module;
      SND_SOC_LPASS_WSA_MACRO = module;
      SND_SOC_LPASS_VA_MACRO = module;
      SND_SOC_QDSP6 = module;
    };
  }
)

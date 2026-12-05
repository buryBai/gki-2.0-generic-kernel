#!/usr/bin/env python3
"""Collect the storage candidates and their ELF module dependencies from one build."""
import hashlib
from pathlib import Path
import shutil
import subprocess
import sys

QSMMU_MODULES = ('qcom-iommu-util-test', 'onyx-qsmmu-diagnostic')
ROOTS = (
    'qcom-pdc', 'qcom_hwspinlock', 'smem', 'spmi-pmic-arb', 'qcom-spmi-pmic',
    'pinctrl-tuna', 'tcsrcc-tuna', 'clk-rpmh', 'gcc-tuna', 'onyx-rpmh-arc',
    'onyx-ufs-gdsc', 'qnoc-tuna-ufs', *QSMMU_MODULES,
    'phy-qcom-qmp-ufs', 'ufs-qcom',
)


# Provider relationships in the Onyx DT / port, independent of ELF imports.
# The PHY reset supplied by ufs-qcom is acquired at phy_init(), after the
# host registers its reset controller. It is not a module load dependency.
PROBE_PROVIDERS = {
    'pinctrl_tuna': ('qcom_pdc',),
    'smem': ('qcom_hwspinlock',),
    'qcom_spmi_pmic': ('spmi_pmic_arb',),
    'gcc_tuna': ('onyx_rpmh_arc',),
    'onyx_ufs_gdsc': ('gcc_tuna', 'onyx_rpmh_arc'),
    'phy_qcom_qmp_ufs': ('clk_rpmh', 'gcc_tuna', 'tcsrcc_tuna', 'onyx_ufs_gdsc'),
    'ufs_qcom': ('phy_qcom_qmp_ufs', 'qnoc_tuna_ufs', 'onyx_qsmmu_diagnostic'),
}


PLATFORM_ALIASES = {
    'qcom_pdc': 'of:N*T*Cqcom,pdcC*',
    'qcom_hwspinlock': 'of:N*T*Cqcom,tcsr-mutexC*',
    'smem': 'of:N*T*Cqcom,smemC*',
    'spmi_pmic_arb': 'of:N*T*Cqcom,spmi-pmic-arbC*',
    'qcom_spmi_pmic': 'of:N*T*Cqcom,spmi-pmicC*',
}


def module_key(name):
    return name.replace('-', '_')


def modinfo(path, field):
    return subprocess.check_output(['modinfo', '-F', field, str(path)], text=True).strip()


def collect(out, evidence):
    release = (out / 'include/config/kernel.release').read_text().strip()
    builtin = {module_key(Path(line).stem) for line in (out / 'modules.builtin').read_text().splitlines()}
    paths = [out / Path(line).with_suffix('.ko') for line in (out / 'modules.order').read_text().splitlines()]
    paths += [out / 'qsmmu-diagnostic' / f'{name}.ko' for name in QSMMU_MODULES]
    index = {}
    for path in paths:
        key = module_key(path.stem)
        if key == 'arm_smmu':
            continue  # The ported driver, not the ACK driver, is the QSMMUv500 candidate.
        if key in index:
            raise ValueError(f'Duplicate module name: {path} and {index[key]}')
        index[key] = path

    ordered = {}
    active = set()

    def visit(key):
        if key in ordered or key in builtin:
            return
        if key in active:
            raise ValueError(f'Module dependency cycle: {key}')
        if key not in index:
            raise ValueError(f'Missing module dependency: {key}')
        path = index[key]
        with path.open('rb') as module:
            header = module.read(20)
        if header[:6] != b'\x7fELF\x02\x01' or header[18:20] != b'\xb7\x00':
            raise ValueError(f'Expected a little-endian AArch64 ELF module: {path}')
        if modinfo(path, 'vermagic').split()[:1] != [release]:
            raise ValueError(f'Unexpected vermagic: {path}')
        deps = [item for item in modinfo(path, 'depends').split(',') if item]
        active.add(key)
        for dep in deps:
            visit(module_key(dep))
        for provider in PROBE_PROVIDERS.get(key, ()):
            visit(provider)
        active.remove(key)
        ordered[key] = (path, deps)

    for name in ROOTS:
        visit(module_key(name))
    for key, alias in PLATFORM_ALIASES.items():
        if key not in ordered or alias not in modinfo(ordered[key][0], 'alias').splitlines():
            raise ValueError(f'Missing platform module or OF alias: {key} ({alias})')
    smmu_deps = ordered['onyx_qsmmu_diagnostic'][1]
    if 'qcom_iommu_util_test' not in map(module_key, smmu_deps):
        raise ValueError('QSMMUv500 must resolve its staged Qualcomm IOMMU utility')
    dest = evidence / 'storage-modules'
    dest.mkdir()
    with (evidence / 'storage-module-dependencies.tsv').open('w') as manifest, \
         (evidence / 'storage-modules.load.candidate').open('w', newline='\n') as load_list, \
         (dest / 'SHA256SUMS').open('w') as sums:
        print('module\tELF_depends', file=manifest)
        for path, deps in ordered.values():
            copy = dest / path.name
            shutil.copyfile(path, copy)
            with copy.open('rb') as data:
                print(f'{hashlib.file_digest(data, "sha256").hexdigest()}  {copy.name}', file=sums)
            print(copy.name, file=load_list)
            print(f'{path.name}\t{",".join(deps)}', file=manifest)


if __name__ == '__main__':
    collect(*map(Path, sys.argv[1:]))

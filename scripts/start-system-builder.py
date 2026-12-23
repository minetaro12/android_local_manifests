#!/usr/bin/env python3
"""One approved S3-SH systemimage builder resize/start. No provisioning or restart loop."""
import argparse
import json
import os
from pathlib import Path
import subprocess
import sys
import time

OUT = Path(__file__).resolve().parents[2] / 'roms/s3-sh/chatgpt/generated'
VM = 's3-sh-builder'
ZONE = 'us-west4-a'
PROJECT = 'gen-lang-client-0781928415'
FLAGS = ['--project='+PROJECT, '--zone='+ZONE, '--quiet']
TARGET = 'e2-standard-16'
# 6h was the original creation value; 12h is the retained system-builder value.
APPROVED_MAX_RUN_SECONDS = {21600, 43200}
FIELDS = 'json(id,name,status,zone,machineType,scheduling,disks,terminationTimestamp,lastStartTimestamp)'


def check(vm, state, types, ident):
    sched = vm['scheduling']
    if not (vm['id'] == ident and vm['name'] == VM and vm['zone'].endswith('/zones/'+ZONE)
            and vm['status'] == state and vm['machineType'].split('/')[-1] in types
            and sched['provisioningModel'] == 'SPOT' and sched['instanceTerminationAction'] == 'STOP'
            and sched['automaticRestart'] is False and sched['onHostMaintenance'] == 'TERMINATE'
            and int(sched['maxRunDuration']['seconds']) in APPROVED_MAX_RUN_SECONDS
            and not int(sched['maxRunDuration'].get('nanos', 0))):
        raise ValueError('Unexpected instance, state, machine type or scheduling')
    expected = {True: (VM, 30), False: ('s3-sh-work', 450)}
    for d in vm['disks']:
        name, size = expected.pop(d['boot'])
        if not (d['source'].endswith('/projects/'+PROJECT+'/zones/'+ZONE+'/disks/'+name)
                and int(d['diskSizeGb']) == size and d['autoDelete'] is False
                and (d['boot'] or d['deviceName'] == name)):
            raise ValueError('Unexpected disk configuration')
    if expected:
        raise ValueError('Missing disk')


def instance(action, *args):
    return subprocess.check_output(['gcloud','compute','instances',action,VM,*FLAGS,*args], text=True)


def main():
    os.umask(0o077)
    reference, = json.loads((OUT/'builder-created.json').read_text())
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--after', help='previous stopped system build session, only after fresh approval')
    args = parser.parse_args()
    folder = OUT/'system-start-20261221'
    previous = None
    if args.after:
        import re
        if not re.fullmatch(r'[0-9]{8}-[0-9]{6}', args.after):
            sys.exit('Expected a previous UTC session ID')
        session = OUT/'builds'/args.after
        if (session/'final-status.txt').read_text().strip() != 'TERMINATED':
            sys.exit('Previous stop not confirmed')
        instance_record = session/'instance.json'
        if instance_record.exists():
            previous = json.loads(instance_record.read_text())
            check(previous, 'RUNNING', {TARGET}, reference['id'])
        else:
            print(f'Previous instance record missing; relying on final-status.txt: {session}',
                  flush=True)
        folder = OUT/('system-retry-after-'+args.after)
    folder.mkdir(exist_ok=True)
    marker = folder/'start-requested'
    if marker.exists():
        sys.exit('Start already requested. No automatic restart.')
    def describe(label, status, types):
        vm = json.loads(instance('describe','--format='+FIELDS))
        (folder/(label+'.json')).write_text(json.dumps(vm, indent=2))
        print(VM, vm['status'], vm['machineType'].split('/')[-1], vm.get('terminationTimestamp',''), flush=True)
        check(vm, status, types, reference['id'])
        return vm

    current = describe('before','TERMINATED',{'e2-standard-8',TARGET})
    if previous and current['machineType'] != previous['machineType']:
        sys.exit('Machine type changed after the last stop')
    if not current['machineType'].endswith('/'+TARGET):
        instance('set-machine-type','--machine-type='+TARGET)
    resized = describe('resized','TERMINATED',{TARGET})
    max_run_hours = int(resized['scheduling']['maxRunDuration']['seconds']) // 3600
    # Consume this approval before submitting the only billable start request.
    marker.touch(exist_ok=False)
    print('Starting', VM, ZONE, TARGET, f'Spot, STOP after {max_run_hours}h', flush=True)
    print('Stop command:', 'gcloud compute instances stop', VM, *FLAGS, flush=True)
    instance('start')
    describe('running','RUNNING',{TARGET})
    # SSH retries do not start or restart any VM.
    command = Path(__file__).with_name('wait-build-disk.sh').read_text() + """
test -f /mnt/build/lineage/build/envsetup.sh || { echo 'Missing build/envsetup.sh'; exit 1; }
nproc
free -h
echo "S3-SH source ready"
"""
    for attempt in range(5):
        result = subprocess.run(['gcloud','compute','ssh',VM,*FLAGS,'--ssh-flag=-T',
                                 '--ssh-flag=-oConnectTimeout=10','--command='+command],
                                stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
        print(result.stdout, flush=True)
        with (folder/'readiness.log').open('a') as log:
            log.write(result.stdout)
        if result.returncode == 0:
            return
        if result.returncode != 255 or attempt == 4:
            sys.exit('VM started but readiness check failed. Check its status and stop if idle.')
        time.sleep(10)


if __name__ == '__main__':
    try:
        main()
    except (KeyError, ValueError, OSError, subprocess.CalledProcessError) as exc:
        sys.exit(str(exc))

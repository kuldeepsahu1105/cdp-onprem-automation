#!/usr/bin/env python3
import argparse
import json
import subprocess
import sys


def score_name(name, preferred):
    score = 100 if name == preferred else 0
    return score + (20 if "coredns" in name.lower() else 0)


def labels_match(selector, labels):
    return bool(selector) and all(labels.get(key) == value for key, value in selector.items())


def choose(items, preferred, kind):
    if not items:
        raise RuntimeError(f"no {kind} candidates")
    ranked = sorted(
        items,
        key=lambda item: (
            score_name(item["metadata"]["name"], preferred),
            item["metadata"]["name"],
        ),
        reverse=True,
    )
    return ranked[0]


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--kubectl", required=True)
    parser.add_argument("--kubeconfig", required=True)
    parser.add_argument("--namespace", required=True)
    parser.add_argument("--preferred-configmap", default="")
    parser.add_argument("--preferred-deployment", default="")
    parser.add_argument("--preferred-service", default="")
    args = parser.parse_args()

    command = [
        args.kubectl,
        "--kubeconfig",
        args.kubeconfig,
        "--namespace",
        args.namespace,
        "get",
        "configmaps,deployments,services",
        "--output",
        "json",
    ]
    result = subprocess.run(command, check=False, capture_output=True, text=True)
    if result.returncode:
        print(result.stderr.strip(), file=sys.stderr)
        return result.returncode

    payload = json.loads(result.stdout)
    items = payload.get("items", [])
    configmaps = [
        item
        for item in items
        if item.get("kind") == "ConfigMap"
        and isinstance(item.get("data", {}).get("Corefile"), str)
    ]
    deployments = [
        item
        for item in items
        if item.get("kind") == "Deployment"
        and (
            "coredns" in item.get("metadata", {}).get("name", "").lower()
            or item.get("spec", {})
            .get("template", {})
            .get("metadata", {})
            .get("labels", {})
            .get("k8s-app")
            == "kube-dns"
        )
    ]

    mounted_pairs = []
    configmaps_by_name = {
        item["metadata"]["name"]: item for item in configmaps
    }
    for deployment in deployments:
        volumes = (
            deployment.get("spec", {})
            .get("template", {})
            .get("spec", {})
            .get("volumes", [])
        )
        for volume in volumes:
            configmap_name = volume.get("configMap", {}).get("name")
            if configmap_name in configmaps_by_name:
                mounted_pairs.append(
                    (deployment, configmaps_by_name[configmap_name])
                )

    if mounted_pairs:
        mounted_pairs.sort(
            key=lambda pair: (
                score_name(
                    pair[1]["metadata"]["name"], args.preferred_configmap
                )
                + score_name(
                    pair[0]["metadata"]["name"], args.preferred_deployment
                ),
                pair[0]["metadata"]["name"],
            ),
            reverse=True,
        )
        deployment, configmap = mounted_pairs[0]
    else:
        configmap = choose(
            configmaps, args.preferred_configmap, "CoreDNS ConfigMap"
        )
        deployment = choose(
            deployments, args.preferred_deployment, "CoreDNS deployment"
        )

    pod_labels = (
        deployment.get("spec", {})
        .get("template", {})
        .get("metadata", {})
        .get("labels", {})
    )
    services = [
        item
        for item in items
        if item.get("kind") == "Service"
        and labels_match(item.get("spec", {}).get("selector", {}), pod_labels)
    ]
    service = choose(services, args.preferred_service, "CoreDNS service")

    print(
        json.dumps(
            {
                "configmap": configmap["metadata"]["name"],
                "deployment": deployment["metadata"]["name"],
                "service": service["metadata"]["name"],
            },
            sort_keys=True,
        )
    )
    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except (KeyError, RuntimeError, ValueError, json.JSONDecodeError) as error:
        print(f"CoreDNS resource discovery failed: {error}", file=sys.stderr)
        raise SystemExit(75)

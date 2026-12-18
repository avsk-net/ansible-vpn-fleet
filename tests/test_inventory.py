import importlib.util
import pathlib

spec = importlib.util.spec_from_file_location(
    "docker_fleet", pathlib.Path(__file__).parents[1] / "inventory" / "docker_fleet.py"
)
docker_fleet = importlib.util.module_from_spec(spec)
spec.loader.exec_module(docker_fleet)


def container(name, ip, region, canary):
    return {
        "Name": f"/{name}",
        "Config": {"Labels": {"fleet.region": region, "fleet.canary": canary}},
        "NetworkSettings": {"Networks": {"vpnfleet": {"IPAddress": ip}}},
    }


def test_groups_by_region_and_tier():
    inv = docker_fleet.build_inventory([
        container("vpn-nl-01", "172.28.0.11", "nl", "true"),
        container("vpn-nl-07", "172.28.0.17", "nl", "false"),
        container("vpn-de-02", "172.28.0.12", "de", "true"),
    ])
    assert inv["vpn_nodes"]["hosts"] == ["vpn-de-02", "vpn-nl-01", "vpn-nl-07"]
    assert inv["region_nl"]["hosts"] == ["vpn-nl-01", "vpn-nl-07"]
    assert inv["canary"]["hosts"] == ["vpn-de-02", "vpn-nl-01"]
    assert inv["rest"]["hosts"] == ["vpn-nl-07"]
    assert inv["_meta"]["hostvars"]["vpn-nl-01"] == {"ansible_host": "172.28.0.11", "region": "nl"}


def test_skips_containers_with_no_address_at_all():
    inv = docker_fleet.build_inventory([container("vpn-nl-01", "", "nl", "true")])
    assert "vpn_nodes" not in inv
    assert inv["_meta"]["hostvars"] == {}


def test_stopped_host_stays_in_inventory_using_its_assigned_address():
    """A down host must appear (and later fail as UNREACHABLE), never silently vanish."""
    c = container("vpn-sg-03", "", "sg", "false")
    c["NetworkSettings"]["Networks"]["vpnfleet"]["IPAMConfig"] = {"IPv4Address": "172.28.0.13"}
    inv = docker_fleet.build_inventory([c])
    assert inv["vpn_nodes"]["hosts"] == ["vpn-sg-03"]
    assert inv["_meta"]["hostvars"]["vpn-sg-03"]["ansible_host"] == "172.28.0.13"


def test_empty_fleet():
    assert docker_fleet.build_inventory([]) == {"_meta": {"hostvars": {}}}

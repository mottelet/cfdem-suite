# Running CFD-DEM simulations with the CFDEM Docker image

The image `cfdem-pfm:24.01-of6` contains a ready-to-use CFD-DEM toolchain, so you
don't have to compile anything:

| Component            | Version        | Role                                   |
|----------------------|----------------|----------------------------------------|
| LIGGGHTS-PFM         | 24.01 (with VTK) | DEM (particles)                      |
| OpenFOAM (Foundation)| 6              | CFD (fluid)                            |
| CFDEMcoupling-PFM    | 24.01          | CFD-DEM coupling (`cfdemSolverPiso`…)  |

Everything is installed in `/opt/cfdem`. The tutorials are in
`/opt/cfdem/CFDEM/CFDEMcoupling/tutorials`.

**Requirements:** a 64-bit Intel/AMD (x86_64) computer with Linux, Windows
(WSL2) or an Intel Mac, and Docker or Podman. About 6 GB of free disk space.
Apple-silicon Macs (M1/M2/…) are not supported natively (the image would run
under slow emulation).

**Docker or Podman?** Either works. This guide always writes `docker`, using only
options that Docker and Podman understand in the same way. To see what your
machine has: `docker --version` or `podman --version`.

> **If your machine has Podman but no `docker` command** (common on Linux
> servers, where Podman needs no administrator daemon), add this line once to
> your `~/.bashrc`:
>
> ```bash
> alias docker=podman
> ```
>
> then open a new terminal (or run `source ~/.bashrc`). From then on every
> `docker …` command of this guide works unchanged.
> An alias only exists in interactive shells; in scripts, cron jobs, etc., write
> `podman` explicitly, or install the `podman-docker` package
> (`sudo apt install podman-docker`) which provides a real `docker` command.

If you have neither, ask your administrator, or install Podman:
`sudo apt install podman` (Debian/Ubuntu) or `sudo dnf install podman`
(Fedora/RHEL/Rocky). Rootless Podman needs a range of sub-user IDs for your
account (`grep $USER /etc/subuid`); the installation usually sets it up.

Differences to know (details in section 3):

| | Docker (Linux) | Podman (rootless) |
|---|---|---|
| image names | `cfdem-pfm:24.01-of6` | same (Podman shows it as `localhost/cfdem-pfm:…`) |
| files created in your folder | belong to root, unless `--user $(id -u):$(id -g)` | belong to you, no option needed |
| `--user` | recommended | not needed (and it can fail, see troubleshooting) |
| SELinux machines | `-v …:/work:Z` | `-v …:/work:Z` |

---

## 1. Get the image

```bash
docker pull ghcr.io/mottelet/cfdem-pfm:24.01-of6
docker tag  ghcr.io/mottelet/cfdem-pfm:24.01-of6 cfdem-pfm:24.01-of6   # short name used below
```

The download is about 1.7 GB. Give the full registry name (`ghcr.io/…`) as above:
Podman has no default registry for short names.

*Without internet access to GitHub:* ask for the file `cfdem-pfm-24.01-of6.tar.gz`
and load it with `docker load -i cfdem-pfm-24.01-of6.tar.gz`.

*Advanced:* build it yourself from the repository
(<https://github.com/mottelet/cfdem-suite>) with
`docker build --build-arg JOBS=8 -t cfdem-pfm:24.01-of6 .` — this takes 1 to 2 hours.

## 2. Check that it works

```bash
docker run --rm cfdem-pfm:24.01-of6 bash -c 'liggghts -h | head -2'
```

You should see `LIGGGHTS (Version LIGGGHTS-PFM 24.01 …)`. (The `head` is run inside
the container on purpose: piping the output of `podman run` into `head` on the
host makes Podman print a harmless `write /dev/stdout: broken pipe` error.)

## 3. Work in a folder of your own

### Two separate worlds

A container is like a small separate computer with its own file system: it
has its own `/opt/cfdem` (the software) and its own `/work`, `/tmp`, … It does
**not** see your home directory or any file of your computer, and **everything
written inside it is thrown away when it exits** (that is what `--rm` means).

So your simulation files must live on *your* computer, and you must explicitly
"plug" a folder of your computer into the container. This is called a *bind
mount* or *volume*, and it is the `-v` option:

```
-v  <folder on your computer> : <where it appears in the container>
        host side                       container side
```

It is not a copy: it is the **same folder** seen from two places. A file created
by the container shows up immediately on your computer, and a file you edit on
your computer with your usual editor is immediately seen by the container.

```
 your computer                          container
 ~/cfdem-work/            ─── -v ───►   /work/
 ~/cfdem-work/ErgunTestMPI/             /work/ErgunTestMPI/
```

### Where do the names `/work` and `/work/case` come from?

Nowhere special: they are just names I chose for the container side, and you
can pick others (`-v "$PWD":/data` works as well). Only the container side is
free; the host side must be an existing folder of your computer. In this
guide:

* `/work` is where we plug your work folder when we only need to copy files,
* `/work/case` is where we plug *one case folder* when we run it, and `-w
  /work/case` ("working directory") makes the container start in it, as if
  you had typed `cd /work/case`.

`"$PWD"` is the shell's name for the current folder (the quotes protect names
containing spaces), so `-v "$PWD":/work/case` means "plug the folder I am in
now as `/work/case`". Use `-v ~/cfdem-work:/work` to name the host folder
explicitly instead.

### Copy a tutorial into your folder

The tutorials are inside the image (in `/opt/cfdem/...`), which you cannot
change and which is discarded after each run. Copy one to your folder first:

```bash
mkdir -p ~/cfdem-work && cd ~/cfdem-work

docker run --rm -v "$PWD":/work cfdem-pfm:24.01-of6 \
    cp -r /opt/cfdem/CFDEM/CFDEMcoupling/tutorials/cfdemSolverPiso/ErgunTestMPI /work/
```

Read it from the container's point of view: "start the image, plug
`~/cfdem-work` as `/work`, run `cp` to copy the tutorial from the image into
`/work`, and exit". Afterwards, `ls ~/cfdem-work` on your computer shows a new
folder `ErgunTestMPI`: it was written into `/work`, which *is* your folder.

Notes:
* **Docker on Linux (not Podman):** add `--user $(id -u):$(id -g)` to every `docker run`, so
  that the files you create belong to you and not to root.
  Docker Desktop (Windows/Mac) and rootless Podman don't need it.
* **Linux with SELinux** (Fedora, Rocky, RHEL…): use `-v "$PWD":/work:Z`.
* **Windows:** use a WSL2 terminal and a folder inside the Linux file system
  (e.g. `~/cfdem-work`), it is much faster than `C:\`.

## 4. Run a test case (Ergun pressure-drop, about 1 minute on 4 cores)

The tutorial `ErgunTestMPI` makes particles fall into a cylinder (DEM), then
blows air through the packed bed (CFD-DEM) and compares the pressure drop with
the Ergun law.

Start an interactive session in the case folder:

```bash
cd ~/cfdem-work/ErgunTestMPI
docker run --rm -it -v "$PWD":/work/case -w /work/case cfdem-pfm:24.01-of6
```

Here the case folder itself is plugged as `/work/case` and the container
starts in it. The other options: `-it` gives you an interactive terminal
(without it you cannot type commands), `--rm` deletes the container at exit
(your files are safe: they are in your folder, not in the container).

You get a shell *inside the container*, where everything is already set up
(OpenFOAM, LIGGGHTS, the solvers). Your prompt changes to something like:

```
root@aeb81d609c23:/work/case#
```

i.e. `user@container-id:current-folder#`: you appear as `root` (inside the
container only, this is not an administrator of your computer), the
hexadecimal number is the container's identifier (different each time), and
you are in `/work/case`. `ls` shows the same files as in the folder on your
computer:

```
root@aeb81d609c23:/work/case# ls
Allrun.sh  CFD  DEM  parCFDDEMrun.sh  parDEMrun.sh  postrun.sh  prerun.sh  prerun_one2one.sh  run.config
```

If you used `--user $(id -u):$(id -g)` (Docker on Linux), the prompt reads
`I have no name!@403edd7a5f73:/work/case$` instead. This is normal and
harmless: the container just doesn't know your user name.

Now run the three steps:

```bash
# 1. fluid mesh
(cd CFD && blockMesh)

# 2. DEM: let the particles settle (4 processes)
(cd DEM && mpirun -np 4 liggghts -in in.liggghts_init)

# 3. coupled CFD-DEM run (4 processes)
cd CFD
decomposePar
rm -f couplingFiles/*
mpirun -np 4 cfdemSolverPiso -parallel
reconstructPar -latestTime      # merge the 4 sub-domains
foamToVTK -latestTime           # (optional) VTK files for ParaView
touch case.foam                 # marker file for ParaView
exit
```

The run is finished when the solver prints `Finalising parallel run`.
Typing `exit` leaves the container (it is deleted), and you are back in your
normal shell. The results are in your folder `~/cfdem-work/ErgunTestMPI`, because
`/work/case` was that folder:

* `CFD/0.1/` — fluid fields at the last time (`p`, `U`, `voidfraction`, …),
* `CFD/VTK/` — the same as VTK files,
* `DEM/post/` — particle dumps.

To run the same thing without an interactive session (for example in a script
or on a cluster node), put the commands in a file `steps.sh` and run
`docker run --rm -v "$PWD":/work/case -w /work/case cfdem-pfm:24.01-of6 bash steps.sh`.

> **Don't use the `Allrun.sh` script of the tutorials** for your own work: it is
> meant for the developers' test suite, and **deletes all the results** when it
> finishes (it also tries to open Octave and a PDF viewer, which are not in the
> image).

### Other tutorials

```bash
docker run --rm cfdem-pfm:24.01-of6 ls /opt/cfdem/CFDEM/CFDEMcoupling/tutorials/cfdemSolverPiso
```

Copy one into your work folder as in section 3 and look at its `DEM/in.liggghts_*`
(particles) and `CFD/system`, `CFD/constant` (fluid and coupling settings).
Some tutorials use more processes (`mpirun -np N`): don't ask for more than the
cores of your computer.

## 5. Look at the results

ParaView is **not** in the image: install it on your own computer
(<https://www.paraview.org/download/>, any recent version) and open the files in
your work folder.

* **Fluid:** open `CFD/case.foam` (this is the empty marker file created above;
  ParaView's *OpenFOAM reader* handles it). Or open the files in `CFD/VTK/`.
* **Particles, VTK output:** to have ParaView-readable particle files, replace
  the `dump` line of the DEM input script with a `custom/vtk` one, e.g.

  ```
  dump dmp all custom/vtk 5000 post/particles_*.vtk id type x y z vx vy vz radius
  ```

  and open `DEM/post/particles_*.vtk` (use *Glyph* or *Point Gaussian* to display
  spheres of radius `radius`). Wall geometry is exported by `mesh/vtk`.
  In the coupled run, the dump line is in `DEM/in.liggghts_run`.
* The default `custom` dump (`DEM/post/dump*.liggghts_run`) is plain text:
  columns are listed in the `dump` line of the input file.

## 6. Good to know

* **Parallel runs:** the image runs MPI on a *single machine* (shared memory);
  multi-node runs are not supported. For the CFD-DEM tutorials, the number of
  processes (`-np`) must match the one used in `decomposePar`
  (`CFD/system/decomposeParDict`, `numberOfSubdomains`).
* **Edit your files** with any editor on your computer, in the shared folder; you
  only need the container to run commands.
* **Disk usage:** `rm -rf CFD/processor*` frees most of the space once
  `reconstructPar` has been done.
* **Updating:** delete the old image with `docker rmi cfdem-pfm:24.01-of6` and
  load the new tar file.

## 7. Troubleshooting

| Symptom | Cause / fix |
|---|---|
| `permission denied` when writing in `/work` | add `--user $(id -u):$(id -g)` (Docker on Linux), or `:Z` on the `-v` option with SELinux |
| `crun: setresgid … Invalid argument` (Podman) | your Podman has only one user-ID mapping (no `/etc/subuid` range): remove `--user`; files you create still belong to you |
| `short-name … did not resolve` / `requested access to the resource is denied` (Podman) | use the full name `ghcr.io/mottelet/cfdem-pfm:24.01-of6` in `pull` |
| `There are not enough slots available` | you asked for more processes than cores: lower `-np` (and `numberOfSubdomains`) |
| Files in the work folder belong to root | Docker on Linux without `--user`; fix with `sudo chown -R $USER .` |
| `exec format error` | wrong CPU architecture (ARM machine): the image is x86_64 only |
| Particles-and-fluid run crashes at the first coupled step | check `couplingFiles/` is empty (`rm -f CFD/couplingFiles/*`) and that the DEM init step finished (`DEM/post/restart/liggghts.restart` exists) |

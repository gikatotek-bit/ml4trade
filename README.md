# ml4t deployment script

One-shot deployment of [stefan-jansen/machine-learning-for-trading](https://github.com/stefan-jansen/machine-learning-for-trading)
on **Ubuntu 24.04.3 LTS**.

## What the script does

1. Installs Ubuntu build dependencies (`build-essential`, HDF5, BLAS, graphviz, image/XML libs, …).
2. Builds and installs **TA-Lib 0.4.0** C library from source into `/usr`.
3. Installs **Miniconda** (latest) into the deploy directory.
4. Clones the `machine-learning-for-trading` repository.
5. Creates the `ml4t` conda environment from `installation/ml4t-base.yml`
   using `mamba` on the `conda-forge` channel.
6. Installs the `TA-Lib` Python bindings on top of the C library.
7. Registers a Jupyter kernel named `ml4t`.
8. Writes an `activate.sh` helper for future sessions.

The script is idempotent — re-running it skips completed steps and updates the rest.

## Usage

```bash
chmod +x deploy.sh
./deploy.sh                 # installs into $HOME/ml4t
./deploy.sh /opt/ml4t       # or pick your own directory
```

Run as a normal user with `sudo` available, or directly as root. `sudo` is only
used for `apt-get`, `make install` (TA-Lib), and `ldconfig`.

## Activating the environment later

```bash
source $HOME/ml4t/activate.sh
jupyter lab
```

## Post-install

Some notebooks need Zipline market data:

```bash
export QUANDL_API_KEY=<your-key>
zipline ingest -b quandl
```

Install chapter-specific packages incrementally as recommended by the upstream
`installation/README.md` to avoid dependency conflicts.

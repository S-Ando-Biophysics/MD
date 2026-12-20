# Codes for MD Simulation

## Download Codes

    git clone https://github.com/S-Ando-Biophysics/MD.git
    cd MD

## Simulation
### Conventional MD Simulation Using AMBER

    bash AMBER_01_LEAP.sh
    bash AMBER_02_PMEMD.sh

### Conventional MD Simulation Using GROMACS

    bash GROMACS_01_LEAP.sh
    bash GROMACS_02_ACPYPE.sh
    bash GROMACS_03_GMX.sh

### Gaussian Accelerated MD Simulation (GaMD)

    bash GaMD_01_LEAP.sh
    bash GaMD_02_PMEMD.sh

### Temperature Replica Exchange MD Simulation (T-REMD)

    bash T-REMD_01_LEAP.sh
    bash T-REMD_02_ACPYPE.sh
    bash T-REMD_03_GMX-MPI.sh

## Post-processing of Simulation Results
### Processing Using AMBER

    bash PROC-AMBER_01_CONV.sh
    bash PROC-AMBER_02_INDEX.sh

### Processing Using GROMACS

    bash PROC-GROMACS_01_INDEX.sh
    bash PROC-GROMACS_02_CONV.sh
    bash PROC-GROMACS_03_OUTPUT.sh

## Analysis

    bash ANALYSIS-CODES/RMSD.sh
    bash ANALYSIS-CODES/RMSF.sh
    bash ANALYSIS-CODES/CLUSTER_GROMOS.sh
    python ANALYSIS-CODES/CLUSTER_PCA-HDBSCAN.py
    bash ANALYSIS-CODES/H-BOND.sh
    python ANALYSIS-CODES/STACKING.py

    bash ANALYSIS-CODES/ALL-FRAMES-1.sh
    bash ANALYSIS-CODES/ALL-FRAMES-2.sh
    bash ANALYSIS-CODES/3DNA.sh
    bash ANALYSIS-CODES/CURVES.sh
    bash ANALYSIS-CODES/FPOCKET-R.sh

## Installation of Required Softwares

### Miniconda

    wget https://repo.anaconda.com/miniconda/Miniconda3-latest-Linux-x86_64.sh
    bash ~/Miniconda3-latest-Linux-x86_64.sh
    source ~/.bashrc

### AMBER (AmberTools)

    tar xvfj ambertools26.tar.bz2
    cd ambertools26_src
    ./update_amber --update
    cd build
    ./run_cmake
    make install
    echo "source ~/ambertools26/amber.sh" >> ~/.bashrc
    source ~/.bashrc

### AMBER (Pmemd)

    tar xvfj pmemd26.tar.bz2
    cd pmemd26_src
    ./update_pmemd --update
    cd build
    ./run_cmake
    make install
    echo "source ~/pmemd26/amber.sh" >> ~/.bashrc
    source ~/.bashrc

### ACPYPE

    conda create -n acpype
    conda activate acpype
    conda install -c conda-forge acpype
    conda deactivate

### GROMACS

    wget https://ftp.gromacs.org/gromacs/gromacs-2026.2.tar.gz
    tar xfz gromacs-2026.2.tar.gz
    cd gromacs-2026.2
    mkdir build
    cd build
    cmake .. -DGMX_BUILD_OWN_FFTW=ON -DREGRESSIONTEST_DOWNLOAD=ON -DGMX_GPU=CUDA
    make -j"$(nproc)"
    sudo make install
    echo 'source /usr/local/gromacs/bin/GMXRC' >> ~/.bashrc
    source ~/.bashrc

### 3DNA

https://github.com/x3dna-dssr/x3dna-v2.4

    sudo apt update
    sudo apt install ruby
    sudo su
    cd /usr/local
    tar -pzxvf x3dna-v2.4-linux-64bit.tar.gz
    cd x3dna-v2.4/bin
    ./x3dna_setup
    exit
    echo 'export X3DNA=/usr/local/x3dna-v2.4' >> ~/.bashrc
    echo 'export PATH="$X3DNA/bin:$PATH"' >> ~/.bashrc
    source ~/.bashrc

### Curves+

https://curvesplus.bsc.es/

    tar -xvf curves+_v3.0nc.tar
    make


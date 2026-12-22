using Niivue
using NIfTI
using Test
using Aqua

@testset "Niivue.jl" begin
    @testset "Aqua" begin
        Aqua.test_all(Niivue)
    end

    @testset "Viewer creation" begin
        @test niivue() isa Niivue.NiivueViewer
        @test niivue(width=800, height=600) isa Niivue.NiivueViewer
    end

    @testset "Volume inputs" begin
        @test niivue(rand(10, 10, 5)) isa Niivue.NiivueViewer
        @test niivue(rand(10, 10, 5, 3)) isa Niivue.NiivueViewer
        @test niivue(rand(Float32, 10, 10, 5)) isa Niivue.NiivueViewer
        @test niivue(rand(Int16, 10, 10, 5)) isa Niivue.NiivueViewer

        url = "https://niivue.github.io/niivue-demo-images/mni152.nii.gz"
        @test niivue(url) isa Niivue.NiivueViewer
        @test niivue([url, url]) isa Niivue.NiivueViewer
        @test niivue(Dict(:url => url, :colormap => "gray")) isa Niivue.NiivueViewer
        @test niivue([Dict(:url => url), url]) isa Niivue.NiivueViewer
    end

    @testset "Mesh inputs" begin
        mesh = "https://niivue.github.io/niivue-demo-images/BrainMesh_ICBM152.lh.mz3"
        @test niivue(meshes=[Dict(:url => mesh)]) isa Niivue.NiivueViewer
        @test niivue(meshes=[mesh]) isa Niivue.NiivueViewer
    end

    @testset "Options and methods" begin
        @test niivue(opts=[("isColorbar", true)]) isa Niivue.NiivueViewer
        @test niivue(methods=[("setCrosshairWidth", 5)]) isa Niivue.NiivueViewer
    end

    @testset "Dynamic method calls" begin
        nv = niivue()
        nv.setCrosshairWidth(5)
        @test nv.methods[] == ["setCrosshairWidth", 5]

        nv.setSliceType(3)
        @test nv.methods[] == ["setSliceType", 3]

        nv("setGamma", 1.5)
        @test nv.methods[] == ["setGamma", 1.5]
    end

    @testset "Dynamic property setting" begin
        nv = niivue()
        nv.isColorbar = true
        @test nv.opts[] == ["isColorbar", true]

        nv.backColor = [0, 0, 0, 1]
        @test nv.opts[] == ["backColor", [0, 0, 0, 1]]
    end

    @testset "Load after creation" begin
        nv = niivue()
        url = "https://niivue.github.io/niivue-demo-images/mni152.nii.gz"

        nv.loadVolumes([url])
        @test nv.methods[][1] == "loadVolumes"
        @test nv.methods[][2][1][:url] == url

        mesh = "https://niivue.github.io/niivue-demo-images/BrainMesh_ICBM152.lh.mz3"
        nv.loadMeshes([mesh])
        @test nv.methods[][1] == "loadMeshes"
        @test nv.methods[][2][1][:url] == mesh
    end

    @testset "resolve_volumes" begin
        url = "https://example.com/file.nii.gz"
        @test Niivue.resolve_volumes(url)[1][:url] == url
        @test Niivue.resolve_volumes(Dict(:url => url))[1][:url] == url
        @test length(Niivue.resolve_volumes([url, url])) == 2

        arr = rand(10, 10, 5)
        v = Niivue.resolve_volumes(arr)[1]
        @test v[:url] isa AbstractVector{UInt8}
        @test v[:name] == "Image.nii"
    end

    @testset "NIfTI conversion" begin
        function roundtrip(volume; ni_args...)
            v = only(Niivue.resolve_volumes(volume; ni_args...))
            path = tempname()
            write(path, v[:url])
            return niread(path)
        end
        header_fields(vol) = [getfield(vol.header, f) for f in fieldnames(typeof(vol.header))]

        raw = reshape(Int16.(1:120), 4, 5, 6)
        orientation = Float32[0 -2 0 10; 1.5 0 0 -20; 0 0 3 30]

        @testset "NIVolume keeps its header (nifti2=$nifti2)" for nifti2 in (false, true)
            vol = NIVolume(raw; orientation, time_step=2, scl_slope=0.5, scl_inter=-3, descrip="scan", nifti2)
            for input in (vol, [vol], Dict(:url => vol))
                out = roundtrip(input)
                @test getaffine(out) == getaffine(vol) == [orientation; 0 0 0 1]
                @test out.header.pixdim == vol.header.pixdim
                @test out.header.pixdim[2:4] == (1.5, 2, 3)
                @test out.header.xyzt_units == vol.header.xyzt_units
                @test out.header.datatype == 4
                @test (out.header.scl_slope, out.header.scl_inter) == (0.5, -3)
                @test out.raw isa Array{Int16,3}
                @test out.raw == raw
                @test out == vol
                @test header_fields(out) == header_fields(vol)
            end
            bytes = Niivue.resolve_volumes(vol)[1][:url]
            @test length(bytes) == vol.header.vox_offset + sizeof(raw)
        end

        @testset "Header of a .hdr/.img pair" for (pair_magic, nifti2) in (
            (b"ni1\0", false), (b"ni2\0\r\n\x1a\n", true), (zeros(UInt8, 4), false), # Analyze 7.5
        )
            vol = NIVolume(raw; orientation, nifti2)
            single_file_magic = vol.header.magic
            vol.header.magic = Tuple(pair_magic)
            out = roundtrip(vol)
            @test out.header.magic == single_file_magic
            @test out.raw == raw
            @test vol.header.magic == Tuple(pair_magic)
        end

        @testset "One-dimensional NIVolume" begin
            @test roundtrip(NIVolume(Int16[1, 2, 3])).raw == [1, 2, 3]
        end

        @testset "Header arguments" begin
            out = roundtrip(raw; voxel_size=(2, 3, 4))
            @test out.raw == raw
            @test out.header.pixdim[2:4] == (2, 3, 4)

            vol = NIVolume(raw; orientation)
            out = @test_logs (:warn, r"ignored") roundtrip(vol; voxel_size=(2, 3, 4))
            @test out.header.pixdim == vol.header.pixdim
        end
    end

    @testset "resolve_meshes" begin
        mesh = "https://example.com/brain.mz3"
        @test Niivue.resolve_meshes(mesh)[1][:url] == mesh
        @test length(Niivue.resolve_meshes([mesh, mesh])) == 2
    end

    @testset "is_local_file" begin
        @test Niivue.is_local_file("file.nii.gz") == true
        @test Niivue.is_local_file("https://x.com/f.nii") == false
        @test Niivue.is_local_file("http://x.com/f.nii") == false
    end

    @testset "Example files parse" begin
        for dir in ["Pluto", "vscode", "scripts"]
            path = joinpath(@__DIR__, "..", "examples", dir)
            isdir(path) || continue
            for f in filter(f -> endswith(f, ".jl"), readdir(path))
                code = read(joinpath(path, f), String)
                @test !isempty(code)
                @test try Meta.parse("begin\n$code\nend"); true catch; false end
            end
        end
    end
end
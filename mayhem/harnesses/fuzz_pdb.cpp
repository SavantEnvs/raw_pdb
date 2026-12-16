// fuzz_pdb: the whole raw_pdb pipeline that upstream's Examples program runs on a PDB file
// (src/Examples/ExampleMain.cpp), driven from an in-memory buffer instead of a memory-mapped file.
//
// ValidateFile -> CreateRawFile -> HasValidDBIStream -> InfoStream -> CreateDBIStream -> the five
// DBI sub-stream validity checks -> the DBI source-info sub-stream (SourceFileStream: every module's
// filename offsets and names) -> TPI -> IPI, then every Example* walker (public/global/module
// symbols, section contributions, function symbols and variables, module lines incl. inlinee lines,
// type records, IPI records). The Example* functions are linked from upstream's src/Examples/*.cpp.
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>

#include "PDB.h"
#include "PDB_RawFile.h"
#include "PDB_InfoStream.h"
#include "PDB_DBIStream.h"
#include "PDB_TPIStream.h"
#include "PDB_IPIStream.h"
#include "PDB_NamesStream.h"

extern void ExamplePDBSize(const PDB::RawFile&, const PDB::DBIStream&);
extern void ExampleContributions(const PDB::RawFile&, const PDB::DBIStream&);
extern void ExampleSymbols(const PDB::RawFile&, const PDB::DBIStream&);
extern void ExampleFunctionSymbols(const PDB::RawFile&, const PDB::DBIStream&);
extern void ExampleFunctionVariables(const PDB::RawFile&, const PDB::DBIStream&, const PDB::TPIStream&);
extern void ExampleLines(const PDB::RawFile&, const PDB::DBIStream&, const PDB::InfoStream&);
extern void ExampleTypes(const PDB::TPIStream&);
extern void ExampleIPI(const PDB::RawFile&, const PDB::InfoStream&, const PDB::TPIStream&, const PDB::IPIStream&);

static bool Ok(PDB::ErrorCode e) { return e == PDB::ErrorCode::Success; }

extern "C" int LLVMFuzzerInitialize(int*, char***)
{
	// The Example* walkers print every record to stdout; libFuzzer reports on stderr.
	if (!freopen("/dev/null", "w", stdout))
	{
		abort();
	}
	return 0;
}

extern "C" int LLVMFuzzerTestOneInput(const uint8_t* data, size_t size)
{
	if (!Ok(PDB::ValidateFile(data, size)))
	{
		return 0;
	}

	const PDB::RawFile rawPdbFile = PDB::CreateRawFile(data);
	if (!Ok(PDB::HasValidDBIStream(rawPdbFile)))
	{
		return 0;
	}

	const PDB::InfoStream infoStream(rawPdbFile);
	if (infoStream.UsesDebugFastLink())
	{
		return 0;
	}

	const PDB::DBIStream dbiStream = PDB::CreateDBIStream(rawPdbFile);
	if (!Ok(dbiStream.HasValidSymbolRecordStream(rawPdbFile)) ||
		!Ok(dbiStream.HasValidPublicSymbolStream(rawPdbFile)) ||
		!Ok(dbiStream.HasValidGlobalSymbolStream(rawPdbFile)) ||
		!Ok(dbiStream.HasValidSectionContributionStream(rawPdbFile)) ||
		!Ok(dbiStream.HasValidImageSectionStream(rawPdbFile)))
	{
		return 0;
	}

	// The DBI source-info sub-stream: its module count, per-module file counts and filename offsets
	// are read from the file. No Example* walker reaches it (ExampleLines uses the Names stream).
	{
		const PDB::SourceFileStream sourceFileStream = dbiStream.CreateSourceFileStream(rawPdbFile);
		size_t nameBytes = 0u;
		for (uint32_t i = 0u; i < sourceFileStream.GetModuleCount(); ++i)
		{
			for (const uint32_t offset : sourceFileStream.GetModuleFilenameOffsets(i))
			{
				nameBytes += strlen(sourceFileStream.GetFilename(offset));
			}
		}
		volatile size_t sink = nameBytes;
		(void)sink;
	}

	if (!Ok(PDB::HasValidTPIStream(rawPdbFile)))
	{
		return 0;
	}
	const PDB::TPIStream tpiStream = PDB::CreateTPIStream(rawPdbFile);

	PDB::IPIStream ipiStream;
	if (infoStream.HasIPIStream())
	{
		const PDB::ErrorCode error = PDB::HasValidIPIStream(rawPdbFile);
		if (error != PDB::ErrorCode::InvalidStream && !Ok(error))
		{
			return 0;
		}
		ipiStream = PDB::CreateIPIStream(rawPdbFile);
	}

	ExamplePDBSize(rawPdbFile, dbiStream);
	ExampleContributions(rawPdbFile, dbiStream);
	ExampleSymbols(rawPdbFile, dbiStream);
	ExampleFunctionSymbols(rawPdbFile, dbiStream);
	ExampleFunctionVariables(rawPdbFile, dbiStream, tpiStream);
	ExampleLines(rawPdbFile, dbiStream, infoStream);
	ExampleTypes(tpiStream);
	ExampleIPI(rawPdbFile, infoStream, tpiStream, ipiStream);
	return 0;
}

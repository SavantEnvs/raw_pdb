// fuzz_pdb_types: the TPI/IPI type-record side of raw_pdb (plus the Info stream's names stream),
// without requiring the DBI stream and its sub-streams to validate first — in upstream's Examples flow
// (src/Examples/ExampleMain.cpp) type decoding only runs after five DBI checks pass, so this target
// gives the fuzzer direct reach into PDB_TPIStream / PDB_IPIStream / PDB_NamesStream and the CodeView
// record walkers in ExampleTypes.cpp / ExampleTypeTable.cpp / ExampleIPI.cpp.
#include <cstdint>
#include <cstdio>
#include <cstdlib>

#include "PDB.h"
#include "PDB_RawFile.h"
#include "PDB_InfoStream.h"
#include "PDB_TPIStream.h"
#include "PDB_IPIStream.h"
#include "PDB_NamesStream.h"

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
	const PDB::InfoStream infoStream(rawPdbFile);
	if (infoStream.UsesDebugFastLink())
	{
		return 0;
	}

	if (!Ok(PDB::HasValidTPIStream(rawPdbFile)))
	{
		return 0;
	}
	const PDB::TPIStream tpiStream = PDB::CreateTPIStream(rawPdbFile);
	ExampleTypes(tpiStream);

	if (infoStream.HasIPIStream() && Ok(PDB::HasValidIPIStream(rawPdbFile)))
	{
		const PDB::IPIStream ipiStream = PDB::CreateIPIStream(rawPdbFile);
		// ExampleIPI also reads the Info stream's names stream (CreateNamesStream).
		ExampleIPI(rawPdbFile, infoStream, tpiStream, ipiStream);
	}
	return 0;
}

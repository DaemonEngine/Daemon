/*
===========================================================================
Daemon BSD Source Code
Copyright (c) 2025, Daemon Developers
All rights reserved.

Redistribution and use in source and binary forms, with or without
modification, are permitted provided that the following conditions are met:
    * Redistributions of source code must retain the above copyright
      notice, this list of conditions and the following disclaimer.
    * Redistributions in binary form must reproduce the above copyright
      notice, this list of conditions and the following disclaimer in the
      documentation and/or other materials provided with the distribution.
    * Neither the name of the Daemon developers nor the
      names of its contributors may be used to endorse or promote products
      derived from this software without specific prior written permission.

THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS "AS IS" AND
ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE IMPLIED
WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE ARE
DISCLAIMED. IN NO EVENT SHALL DAEMON DEVELOPERS BE LIABLE FOR ANY
DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL DAMAGES
(INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES;
LOSS OF USE, DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND
ON ANY THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT
(INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE OF THIS
SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.
===========================================================================
*/

#include <algorithm>

#include "CvarSystem.h"
#include "OmpSystem.h"

#if defined(_OPENMP)
#include "omp.h"
#endif

#if defined(_OPENMP)
static Cvar::Range<Cvar::Cvar<int>> common_ompThreads(
	"common.ompThreads", "OpenMP threads", Cvar::NONE, 0, 0, 32 );

#if !defined(_MSC_VER)
static Cvar::Range<Cvar::Cvar<int>> common_ompSpinCount(
	"common.ompSpinCount", "OpenMP spin count", Cvar::NONE, 30000000, -1, 60000000);
#endif

static Cvar::Range<Cvar::Cvar<int>> common_ompProcBind(
	"common.ompProcBind", "OpenMP processor bind (0: false, 1: true, 2: close, 3: spread)", Cvar::NONE, 2, 0, 3);
#endif

namespace Omp {
#if defined(_OPENMP)
static int ompMaxThreads = 1;
#endif

static int ompThreads = 1;

static void ReadMaxThreads()
{
#if defined(_OPENMP)
	ompMaxThreads = omp_get_max_threads();
#endif
}

void EnlistThreads()
{
#if defined(_OPENMP)
	omp_set_num_threads( ompThreads );
#endif
}

void SetupThreads()
{
#if defined(_OPENMP)
	if ( common_ompThreads.Get() )
	{
		ompThreads = common_ompThreads.Get();
	}
	else
	{
		/* Only GCC and Clang on Linux and MinGW have been tested for performance yet,
		We currently not enable OpenMP in releases on other systems yet. */
		#if defined(__MINGW32__)
		/* On Windows with a MinGW build, using all available threads is known to
		work best with:

		- 4 threads on low-end 4-cores (no SMT) Ryzen 3 3200G.

		It has not been tested yet on a Windows system where ompMaxThreads > 4.

		At least on Wine over Linux, using a few amount of threads is known to work
		best with:

		- 4 threads on high-end 16-cores/32-threads Ryzen Threadripper PRO 3955WX.

		Performance regression has been observed above 4 threads on Wine on Linux. */
		constexpr int threadDivisor = 1;
		constexpr int threadCap = 4;
		#else
		/* On Linux, using half threads than available is known to work best with:

		- 2 threads on low-end 4-core (no SMT) Ryzen 3 3200G,
		- 16 threads on high-end 16-cores/32-threads Ryzen Threadripper PRO 3955WX.

		It has not been tested yet on a system where ompMaxThreads / 2 > 16. */
		constexpr int threadDivisor = 2;
		constexpr int threadCap = 16;
		#endif

		switch( ompMaxThreads )
		{
			case 1:
				ompThreads = 1;
				break;
			case 2:
			case 3:
				ompThreads = 2;
				break;
			default:
				ompThreads = std::min( ompMaxThreads / threadDivisor, threadCap );
		}
	}
#endif

	EnlistThreads();
}

static void SetupSpinCount()
{
#if defined(_OPENMP)
#if !defined(_MSC_VER)
	std::string spinCount = common_ompSpinCount.Get() == -1
		? "INFINITE"
		: Str::Format( "%d", common_ompSpinCount.Get() );

	Sys::SetEnv( "GOMP_SPINCOUNT", spinCount.c_str() );
#endif

	std::string procBind = "FALSE";

	switch ( common_ompProcBind.Get() )
	{
		case 1:
			procBind = "TRUE";
			break;
		case 2:
			procBind = "CLOSE";
			break;
		case 3:
			procBind = "SPREAD";
			break;
		default:
			break;
	}

	Sys::SetEnv( "OMP_PROC_BIND", procBind.c_str() );
#endif
}

void Init()
{
	SetupSpinCount();
	ReadMaxThreads();
	SetupThreads();
}

int GetThreads()
{
	return ompThreads;
}
}

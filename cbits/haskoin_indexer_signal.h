/*
 * The action of a signal as the system holds it, for haskoin-indexer: not
 * a kernel, but the one call of the system that the Haskell libraries of
 * the package do not give.
 *
 * Why: a run of the indexer for a program that embeds it catches SIGINT
 * and SIGTERM, and puts the handlers before back when it returns
 * (Haskoin.Indexer.Managed.Nodes). GHC's runtime catches SIGINT in a way
 * of its own: a handler that the system resets to the default action as
 * it runs it (SA_RESETHAND), so that a second Ctrl-C ends a program that
 * no longer answers. installHandler of the package unix tells that
 * handler as one that runs at each signal, and would put it back so. Only
 * the system knows the difference, and only sigaction(2) asks it.
 *
 * The contract. "signal" is the number of a signal. The call asks the
 * system for its action, and changes nothing. It answers
 * HASKOIN_INDEXER_SIGNAL_DEFAULT when the action is the default one,
 * HASKOIN_INDEXER_SIGNAL_ONCE when it is a handler that the system resets
 * to the default as it runs it, HASKOIN_INDEXER_SIGNAL_OTHER for every
 * other action, or -1 when sigaction fails, with errno set.
 *
 * Haskoin.Indexer.Managed.Nodes.catchSignals is the Haskell binding.
 */

#ifndef HASKOIN_INDEXER_SIGNAL_H
#define HASKOIN_INDEXER_SIGNAL_H

enum haskoin_indexer_signal_action {
    HASKOIN_INDEXER_SIGNAL_DEFAULT = 0,
    HASKOIN_INDEXER_SIGNAL_ONCE = 1,
    HASKOIN_INDEXER_SIGNAL_OTHER = 2
};

int haskoin_indexer_signal_action(int signal);

#endif

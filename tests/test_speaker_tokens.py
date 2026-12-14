from echonote.storage import _replace_speaker_tokens


def test_swapping_names_preserves_original_attribution():
    assert _replace_speaker_tokens("Ann asked Anna.", {"Ann": "Anna", "Anna": "Ann"}) == "Anna asked Ann."


def test_punctuation_and_replacement_backslashes_are_literal():
    assert _replace_speaker_tokens("Alex (PM) spoke.", {"Alex (PM)": r"A\B"}) == r"A\B spoke."
